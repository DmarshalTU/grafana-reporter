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
## - DB_PATH: SQLite database file path (default: "alerts.db")
## - TEAMS_WEBHOOK_URL: Teams incoming webhook URL (optional)
## - REPORT_SCHEDULE_TIME: Auto-report time e.g. "18:00" (default: "18:00")

import std/[os, strutils]
import core/[protocol, database, transport_stdio, transport_http]
import tools/[registry, echo, alerts, report]


proc initializeTools(db: Database): ToolRegistry =
  ## Initialize and register all available tools.
  ##
  ## Add new tool registrations here following this pattern:
  ##   registerYourTool(result, db)
  result = newToolRegistry()
  registerEcho(result)
  registerAlerts(result, db)
  registerReport(result, db)


proc stdioWorker() {.thread.} =
  ## Thread worker for STDIO transport in "both" mode.
  ## Creates its own DB connection and tool registry.
  let state = AppState(
    serverName: getEnv("SERVER_NAME", "mcp-server"),
    serverVersion: getEnv("SERVER_VERSION", "0.1.0")
  )
  let dbPath = getEnv("DB_PATH", "alerts.db")
  let db = initDatabase(dbPath)
  let reg = initializeTools(db)
  runStdio(state, reg)


proc main() =
  let name = getEnv("SERVER_NAME", "mcp-server")
  let version = getEnv("SERVER_VERSION", "0.1.0")
  let transport = getEnv("MCP_TRANSPORT_MODE", "both")
  let dbPath = getEnv("DB_PATH", "alerts.db")

  let state = AppState(serverName: name, serverVersion: version)

  # Initialize database (creates tables if needed)
  let db = initDatabase(dbPath)
  stderr.writeLine("Database initialized: " & dbPath)

  case transport
  of "stdio":
    # STDIO mode only: Read from stdin, write to stdout
    let reg = initializeTools(db)
    runStdio(state, reg)

  of "http":
    # HTTP mode only: Run as async HTTP server with webhook + scheduler
    let host = getEnv("HOST", "0.0.0.0")
    let port = getEnv("PORT", "3000").parseInt().uint16
    let reg = initializeTools(db)
    runHttp(state, reg, db, host, port)

  of "both":
    # Both modes: Run STDIO in background thread, HTTP in foreground
    let host = getEnv("HOST", "0.0.0.0")
    let port = getEnv("PORT", "3000").parseInt().uint16

    # Spawn STDIO server in background thread (creates own DB connection)
    var thread: Thread[void]
    createThread(thread, stdioWorker)

    # Run HTTP server in foreground (blocking)
    let reg = initializeTools(db)
    runHttp(state, reg, db, host, port)

    joinThread(thread)

  else:
    stderr.writeLine("Error: Invalid transport mode '" & transport &
      "'. Must be 'stdio', 'http', or 'both'")
    quit(1)


when isMainModule:
  main()
