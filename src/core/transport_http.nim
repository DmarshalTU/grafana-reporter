## HTTP Transport
##
## Implements MCP protocol over HTTP using Nim's standard library
## asynchttpserver. Provides JSON-RPC 2.0 endpoints, health checks,
## metrics, and SSE-compatible streaming.
##
## Endpoints:
## - POST /mcp, POST / : Main MCP JSON-RPC endpoint
## - GET /health, GET / : Health check
## - GET/POST/DELETE/OPTIONS /sse : Streamable HTTP (SSE-compatible)
## - GET /tools/sse : Legacy tools discovery
## - GET /metrics : Request counter

import std/[asynchttpserver, asyncdispatch, json, strutils, strformat]
import protocol, handlers
import ../tools/registry


proc runHttp*(state: AppState, reg: ToolRegistry, host: string, port: uint16) =
  ## Run the MCP server in HTTP mode.
  ##
  ## Starts an async HTTP server with optimized settings. The server
  ## handles MCP protocol requests over HTTP/JSON-RPC 2.0.
  stderr.writeLine("MCP Server Starting (HTTP mode)")
  stderr.writeLine("  Name: " & state.serverName)
  stderr.writeLine("  Version: " & state.serverVersion)
  stderr.writeLine(fmt"  Bind Address: {host}:{port}")
  stderr.writeLine("  MCP Protocol: JSON-RPC 2.0")

  var requestCounter = 0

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
        ("Access-Control-Allow-Origin", "*"),
        ("Access-Control-Allow-Methods", "GET, POST, OPTIONS, DELETE"),
        ("Access-Control-Allow-Headers", "Content-Type")
      ])

      # CORS headers for preflight requests
      let corsHeaders = newHttpHeaders([
        ("Access-Control-Allow-Origin", "*"),
        ("Access-Control-Allow-Methods", "GET, POST, OPTIONS, DELETE"),
        ("Access-Control-Allow-Headers", "Content-Type")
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
            let errResp = makeErrorResponse(
              newJNull(), ParseErrorCode, "Parse error: " & e.msg)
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
            let errResp = makeErrorResponse(
              newJNull(), ParseErrorCode, "Parse error: " & e.msg)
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

      of "/metrics":
        await req.respond(Http200,
          $(%*{"requests_total": requestCounter, "status": "ok"}),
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
            let errResp = makeErrorResponse(
              newJNull(), ParseErrorCode, "Parse error: " & e.msg)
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
