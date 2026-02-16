## STDIO Transport
##
## Implements MCP protocol over standard input/output for compatibility
## with MCP Inspector and local development. Reads JSON-RPC requests
## line-by-line from stdin and writes responses to stdout. All logging
## goes to stderr to avoid interfering with the JSON-RPC protocol stream.

import std/[json, strutils]
import protocol, handlers
import ../tools/registry


proc runStdio*(state: AppState, reg: ToolRegistry) =
  ## Run the MCP server in STDIO mode.
  ##
  ## Processes requests synchronously (one at a time). Skips
  ## notifications (requests without IDs). Flushes after each
  ## response for low latency.
  stderr.writeLine("MCP Server Starting (STDIO mode)")
  stderr.writeLine("  Name: " & state.serverName)
  stderr.writeLine("  Version: " & state.serverVersion)
  stderr.writeLine("  MCP Protocol: JSON-RPC 2.0")

  while true:
    try:
      let line = stdin.readLine()
      if line.strip().len == 0:
        continue

      var request: MCPRequest
      try:
        request = parseMCPRequest(line)
      except CatchableError as e:
        # Parse failed - try to extract ID for a proper error response
        stderr.writeLine("Parse error: " & e.msg)
        try:
          let partial = parseJson(line)
          if partial.hasKey("id"):
            let errResp = makeErrorResponse(
              partial["id"], ParseErrorCode,
              "Parse error: " & e.msg
            )
            stdout.writeLine($errResp.toJson())
            stdout.flushFile()
        except CatchableError:
          discard
        continue

      # Skip notifications (requests without ID)
      if request.id.kind == JNull:
        if request.`method` == "notifications/initialized":
          # Client finished initialization - acknowledge silently
          continue
        continue

      # Process request and send response
      let response = handleRequest(state, reg, request)
      stdout.writeLine($response.toJson())
      stdout.flushFile()

    except IOError:
      break
    except EOFError:
      break
