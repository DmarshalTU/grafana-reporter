## MCP Server Entry Point
##
## Main entry point for the Model Context Protocol server. Parses
## environment variables to determine the transport mode (STDIO, HTTP,
## or both) and server configuration, then starts the appropriate
## server implementation.
##
## Environment Variables:
## - SERVER_NAME: Name of the server (default: "mcp-server")
## - SERVER_VERSION: Version string (default: "0.1.0")
## - MCP_TRANSPORT_MODE: "stdio", "http", or "both" (default: "both")
## - HOST: Bind address for HTTP mode (default: "0.0.0.0")
## - PORT: Port number for HTTP mode (default: 3000)

import std/[os, strutils]
import core/[protocol, transport_stdio, transport_http]
import tools/[registry, echo]


proc initializeTools(): ToolRegistry =
  ## Initialize and register all available tools.
  ##
  ## Add new tool registrations here following this pattern:
  ##   registerYourTool(result)
  result = newToolRegistry()
  registerEcho(result)


proc stdioWorker() {.thread.} =
  ## Thread worker for STDIO transport in "both" mode.
  ## Creates its own tool registry to avoid cross-thread sharing issues.
  let state = AppState(
    serverName: getEnv("SERVER_NAME", "mcp-server"),
    serverVersion: getEnv("SERVER_VERSION", "0.1.0")
  )
  let reg = initializeTools()
  runStdio(state, reg)


proc main() =
  let name = getEnv("SERVER_NAME", "mcp-server")
  let version = getEnv("SERVER_VERSION", "0.1.0")
  let transport = getEnv("MCP_TRANSPORT_MODE", "both")

  let state = AppState(serverName: name, serverVersion: version)

  case transport
  of "stdio":
    # STDIO mode only: Read from stdin, write to stdout
    let reg = initializeTools()
    runStdio(state, reg)

  of "http":
    # HTTP mode only: Run as async HTTP server
    let host = getEnv("HOST", "0.0.0.0")
    let port = getEnv("PORT", "3000").parseInt().uint16
    let reg = initializeTools()
    runHttp(state, reg, host, port)

  of "both":
    # Both modes: Run STDIO in background thread, HTTP in foreground
    let host = getEnv("HOST", "0.0.0.0")
    let port = getEnv("PORT", "3000").parseInt().uint16

    # Spawn STDIO server in background thread
    var thread: Thread[void]
    createThread(thread, stdioWorker)

    # Run HTTP server in foreground (blocking)
    let reg = initializeTools()
    runHttp(state, reg, host, port)

    joinThread(thread)

  else:
    stderr.writeLine("Error: Invalid transport mode '" & transport &
      "'. Must be 'stdio', 'http', or 'both'")
    quit(1)


when isMainModule:
  main()
