## HTTP Transport
##
## Implements MCP protocol over HTTP using Nim's standard library
## asynchttpserver. Provides JSON-RPC 2.0 endpoints, health checks,
## metrics, SSE-compatible streaming, and Grafana webhook receiver.
##
## Endpoints:
## - POST /mcp, POST / : Main MCP JSON-RPC endpoint
## - GET /health, GET / : Health check
## - GET/POST/DELETE/OPTIONS /sse : Streamable HTTP (SSE-compatible)
## - GET /tools/sse : Legacy tools discovery
## - GET /metrics : Request counter
## - POST /webhook/grafana : Grafana alert webhook receiver

import std/[asynchttpserver, asyncdispatch, json, strutils, strformat, os]
import protocol, handlers, database, scheduler
import ../tools/registry

const
  MaxWebhookBodySize = 1_048_576  ## Maximum webhook request body size (1 MB)


proc runHttp*(state: AppState, reg: ToolRegistry, db: Database,
    host: string, port: uint16) =
  ## Run the MCP server in HTTP mode.
  ##
  ## Starts an async HTTP server with optimized settings. The server
  ## handles MCP protocol requests over HTTP/JSON-RPC 2.0, receives
  ## Grafana alert webhooks, and runs the daily report scheduler.
  ##
  ## Security features:
  ## - Configurable CORS origin via ``CORS_ORIGIN`` env var (default ``*``)
  ## - Request body size limit on webhook endpoint (1 MB)
  ## - Optional API key authentication on webhook via ``WEBHOOK_API_KEY`` env var
  stderr.writeLine("MCP Server Starting (HTTP mode)")
  stderr.writeLine("  Name: " & state.serverName)
  stderr.writeLine("  Version: " & state.serverVersion)
  stderr.writeLine(fmt"  Bind Address: {host}:{port}")
  stderr.writeLine("  MCP Protocol: JSON-RPC 2.0")

  # Start the daily report scheduler
  let scheduleTime = getEnv("REPORT_SCHEDULE_TIME", "18:00")
  let teamsUrl = getEnv("TEAMS_WEBHOOK_URL", "")
  if scheduleTime.len > 0:
    asyncCheck startScheduler(db, teamsUrl, scheduleTime)

  # Security configuration from environment
  let corsOrigin = getEnv("CORS_ORIGIN", "*")
  let webhookApiKey = getEnv("WEBHOOK_API_KEY", "")

  if webhookApiKey.len > 0:
    stderr.writeLine("  Webhook auth: API key enabled")
  else:
    stderr.writeLine("  Webhook auth: DISABLED (set WEBHOOK_API_KEY to enable)")

  if corsOrigin != "*":
    stderr.writeLine("  CORS origin: " & corsOrigin)

  var requestCounter = 0
  var webhookCounter = 0

  proc handler(req: Request) {.async.} =
    {.cast(gcsafe).}:
      # Standard JSON response headers with security
      let jsonHeaders = newHttpHeaders([
        ("Content-Type", "application/json"),
        ("X-Content-Type-Options", "nosniff"),
        ("X-Frame-Options", "DENY"),
        ("X-XSS-Protection", "1; mode=block")
      ])

      # SSE response headers
      let sseHeaders = newHttpHeaders([
        ("Content-Type", "text/event-stream"),
        ("Cache-Control", "no-cache, no-store, must-revalidate"),
        ("X-Accel-Buffering", "no"),
        ("Access-Control-Allow-Origin", corsOrigin),
        ("Access-Control-Allow-Methods", "GET, POST, OPTIONS, DELETE"),
        ("Access-Control-Allow-Headers", "Content-Type, Authorization, X-API-Key")
      ])

      # CORS headers for preflight requests
      let corsHeaders = newHttpHeaders([
        ("Access-Control-Allow-Origin", corsOrigin),
        ("Access-Control-Allow-Methods", "GET, POST, OPTIONS, DELETE"),
        ("Access-Control-Allow-Headers", "Content-Type, Authorization, X-API-Key")
      ])

      case req.url.path
      of "/health":
        await req.respond(Http200,
          $(%*{"status": "ok", "service": "mcp-server"}), jsonHeaders)

      of "/mcp":
        if req.reqMethod == HttpPost:
          inc requestCounter
          try:
            let mcpReq = parseMCPRequest(req.body)
            let response = handleRequest(state, reg, mcpReq)
            await req.respond(Http200, $response.toJson(), jsonHeaders)
          except CatchableError as e:
            stderr.writeLine("MCP parse error: " & e.msg)
            let errResp = makeErrorResponse(
              newJNull(), ParseErrorCode, "Invalid JSON-RPC request")
            await req.respond(Http200, $errResp.toJson(), jsonHeaders)
        else:
          await req.respond(Http405, "Method Not Allowed")

      of "/sse":
        case req.reqMethod
        of HttpGet:
          # SSE connection - send connection acknowledgment
          let initData = %*{"type": "connection", "status": "connected"}
          let sseData = "data: " & $initData & "\n\n"
          await req.respond(Http200, sseData, sseHeaders)

        of HttpPost:
          # Process MCP request, return as SSE event
          inc requestCounter
          try:
            let mcpReq = parseMCPRequest(req.body)
            let response = handleRequest(state, reg, mcpReq)
            let sseData = "data: " & $response.toJson() & "\n\n"
            await req.respond(Http200, sseData, sseHeaders)
          except CatchableError as e:
            stderr.writeLine("SSE parse error: " & e.msg)
            let errResp = makeErrorResponse(
              newJNull(), ParseErrorCode, "Invalid JSON-RPC request")
            let sseData = "data: " & $errResp.toJson() & "\n\n"
            await req.respond(Http200, sseData, sseHeaders)

        of HttpDelete:
          # StreamableHttp cleanup
          await req.respond(Http200, "", corsHeaders)

        of HttpOptions:
          # CORS preflight
          await req.respond(Http200, "", corsHeaders)

        else:
          await req.respond(Http405, "Method Not Allowed")

      of "/tools/sse":
        # Legacy tools discovery endpoint
        var toolsJson = newJArray()
        for tool in reg.tools:
          toolsJson.add(%*{
            "name": tool.name,
            "description": tool.description,
            "inputSchema": tool.inputSchema
          })
        let data = %*{"tools": toolsJson, "count": toolsJson.len}
        let sseData = "data: " & $data & "\n\n"
        await req.respond(Http200, sseData, sseHeaders)

      of "/webhook/grafana":
        # Grafana alert webhook receiver
        if req.reqMethod == HttpPost:
          # Enforce body size limit
          if req.body.len > MaxWebhookBodySize:
            await req.respond(Http413,
              $(%*{"error": "Request body too large"}), jsonHeaders)
            return

          # Verify API key if configured
          if webhookApiKey.len > 0:
            let providedKey = req.headers.getOrDefault("X-API-Key")
            if providedKey != webhookApiKey:
              await req.respond(Http401,
                $(%*{"error": "Unauthorized"}), jsonHeaders)
              return

          inc webhookCounter
          try:
            let payload = parseJson(req.body)
            let alerts = payload{"alerts"}
            if alerts != nil and alerts.kind == JArray:
              var inserted = 0
              for alert in alerts:
                let status = alert{"status"}.getStr("unknown")
                let labels = alert{"labels"}
                let alertName = labels{"alertname"}.getStr("unknown")
                let instance = labels{"instance"}.getStr("")
                let labelsJson = if labels != nil: $labels else: "{}"
                let annotations = alert{"annotations"}
                let annotationsJson = if annotations != nil: $annotations else: "{}"
                let startsAt = alert{"startsAt"}.getStr("")
                let endsAt = alert{"endsAt"}.getStr("")
                let fingerprint = alert{"fingerprint"}.getStr("")
                let generatorUrl = alert{"generatorURL"}.getStr("")
                let values = alert{"values"}
                let valuesJson = if values != nil: $values else: "{}"

                db.insertAlert(status, alertName, instance, labelsJson,
                  annotationsJson, startsAt, endsAt, fingerprint,
                  generatorUrl, valuesJson)
                inc inserted

              await req.respond(Http200,
                $(%*{"status": "ok", "alerts_received": inserted}),
                jsonHeaders)
            else:
              await req.respond(Http400,
                $(%*{"error": "Missing or invalid 'alerts' array"}),
                jsonHeaders)
          except CatchableError as e:
            stderr.writeLine("Webhook parse error: " & e.msg)
            await req.respond(Http400,
              $(%*{"error": "Invalid webhook payload"}), jsonHeaders)
        else:
          await req.respond(Http405, "Method Not Allowed")

      of "/metrics":
        await req.respond(Http200,
          $(%*{"requests_total": requestCounter,
               "webhooks_total": webhookCounter, "status": "ok"}),
          jsonHeaders)

      of "/":
        if req.reqMethod == HttpPost:
          # Also accept JSON-RPC on root path
          inc requestCounter
          try:
            let mcpReq = parseMCPRequest(req.body)
            let response = handleRequest(state, reg, mcpReq)
            await req.respond(Http200, $response.toJson(), jsonHeaders)
          except CatchableError as e:
            stderr.writeLine("Root parse error: " & e.msg)
            let errResp = makeErrorResponse(
              newJNull(), ParseErrorCode, "Invalid JSON-RPC request")
            await req.respond(Http200, $errResp.toJson(), jsonHeaders)
        else:
          # GET / serves as health check
          await req.respond(Http200,
            $(%*{"status": "ok", "service": "mcp-server"}), jsonHeaders)

      else:
        await req.respond(Http404,
          $(%*{"error": "Not Found"}), jsonHeaders)

  let server = newAsyncHttpServer()
  stderr.writeLine(fmt"  Listening on {host}:{port}")
  waitFor server.serve(Port(port), handler, host)
