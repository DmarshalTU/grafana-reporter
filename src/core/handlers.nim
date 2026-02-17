## MCP Request Handlers
##
## Contains the shared request routing and method handler implementations
## used by both STDIO and HTTP transports. Implements the MCP protocol
## methods: initialize, tools/list, and tools/call.

import std/[json, options]
import protocol
import ../tools/registry


proc handleInitialize*(state: AppState, id: JsonNode): MCPResponse =
  ## Handle MCP initialize method.
  ##
  ## Returns the protocol version, server capabilities, and server
  ## information. This is the first method called by MCP clients
  ## to establish a connection.
  makeResponse(id, %*{
    "protocolVersion": McpProtocolVersion,
    "capabilities": {
      "tools": {}
    },
    "serverInfo": {
      "name": state.serverName,
      "version": state.serverVersion
    }
  })


proc handleToolsList*(reg: ToolRegistry, id: JsonNode): MCPResponse =
  ## Handle MCP tools/list method.
  ##
  ## Returns all registered tools with their names, descriptions,
  ## and input schemas. Allows clients to discover available tools.
  var toolsJson = newJArray()
  for tool in reg.tools:
    toolsJson.add(%*{
      "name": tool.name,
      "description": tool.description,
      "inputSchema": tool.inputSchema
    })
  makeResponse(id, %*{"tools": toolsJson})


proc handleToolsCall*(reg: ToolRegistry, id: JsonNode,
    params: JsonNode): MCPResponse =
  ## Handle MCP tools/call method.
  ##
  ## Extracts the tool name and arguments from params, looks up the
  ## tool handler, executes it, and formats the result according to
  ## MCP content response format.
  if params == nil:
    return makeErrorResponse(id, InvalidParamsCode, "Invalid params")

  let toolName = params{"name"}.getStr("")
  let arguments = if params.hasKey("arguments"): params["arguments"]
                  else: newJObject()

  try:
    let toolResult = reg.callTool(toolName, arguments)
    makeResponse(id, %*{
      "content": [{"type": "text", "text": $toolResult}],
      "isError": false
    })
  except ToolError as e:
    makeResponse(id, %*{
      "content": [{"type": "text", "text": "Error: " & e.msg}],
      "isError": true
    })
  except CatchableError as e:
    stderr.writeLine("Internal tool error [" & toolName & "]: " & e.msg)
    makeResponse(id, %*{
      "content": [{"type": "text", "text": "Internal server error"}],
      "isError": true
    })


proc handleRequest*(state: AppState, reg: ToolRegistry,
    req: MCPRequest): MCPResponse =
  ## Route an MCP request to the appropriate handler based on method name.
  ##
  ## Supported methods:
  ## - "initialize": Establish connection, return server capabilities
  ## - "tools/list": List all available tools
  ## - "tools/call": Execute a specific tool
  case req.`method`
  of "initialize":
    handleInitialize(state, req.id)
  of "tools/list":
    handleToolsList(reg, req.id)
  of "tools/call":
    handleToolsCall(reg, req.id, req.params)
  else:
    makeErrorResponse(req.id, MethodNotFoundCode,
      "Method not found: " & req.`method`)
