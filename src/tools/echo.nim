## Echo Tool Implementation
##
## Example tool that demonstrates the basic structure for implementing
## MCP tools. The echo tool takes a message parameter and returns it,
## optionally with a configurable prefix from kmcp.yaml.

import std/json
import registry
import ../core/[protocol, utils]


proc registerEcho*(reg: ToolRegistry) =
  ## Register the echo tool with the tool registry.
  ##
  ## Defines the tool's metadata (name, description, input schema) and
  ## implements the handler function. This pattern should be followed
  ## when adding new tools.
  let tool = MCPTool(
    name: "echo",
    description: "Echo a message back to the client.",
    inputSchema: %*{
      "type": "object",
      "properties": {
        "message": {
          "type": "string",
          "description": "The message to echo"
        }
      },
      "required": ["message"]
    }
  )

  proc handler(args: JsonNode): JsonNode {.closure, gcsafe.} =
    # Extract and validate the required "message" parameter
    let message = args{"message"}.getStr("")
    if message.len == 0:
      raise newException(ToolError, "Missing required parameter: message")

    # Load optional prefix from tool configuration
    let config = getToolConfig("echo")
    let prefix = config{"prefix"}.getStr("")

    # Build result with optional prefix
    let resultMsg = if prefix.len == 0: message
                    else: prefix & message

    return %*{"result": resultMsg}

  reg.register(tool, handler)
