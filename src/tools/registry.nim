## Tool Registry
##
## Manages registration and lookup of MCP tools and their handlers.
## Each tool consists of a definition (MCPTool) and a handler function
## that executes when the tool is called.

import std/[json, tables]
import ../core/protocol

type
  ToolError* = object of CatchableError
    ## Error raised by tool handlers when execution fails.

  ToolHandler* = proc(args: JsonNode): JsonNode {.closure, gcsafe.}
    ## Tool handler function type.
    ## Takes JSON arguments and returns a JSON result.
    ## Should raise ToolError on failure.

  ToolRegistry* = ref object
    ## Registry of available MCP tools.
    ## Maintains tool definitions for discovery (tools/list) and
    ## handler functions for execution (tools/call).
    tools*: seq[MCPTool]
    handlers*: Table[string, ToolHandler]


proc newToolRegistry*(): ToolRegistry =
  ## Create a new empty tool registry.
  ToolRegistry(
    tools: @[],
    handlers: initTable[string, ToolHandler]()
  )


proc register*(registry: ToolRegistry, tool: MCPTool, handler: ToolHandler) =
  ## Register a tool with the registry.
  ##
  ## Adds the tool definition to the tools list and stores the handler
  ## in the handlers map for execution when tools/call is invoked.
  registry.handlers[tool.name] = handler
  registry.tools.add(tool)


proc callTool*(registry: ToolRegistry, name: string, args: JsonNode): JsonNode =
  ## Execute a registered tool by name.
  ##
  ## Looks up the tool handler in the registry and executes it with
  ## the provided arguments. Raises ToolError if the tool is not found
  ## or if the handler fails.
  if name notin registry.handlers:
    raise newException(ToolError, "Unknown tool: " & name)
  try:
    result = registry.handlers[name](args)
  except ToolError:
    raise
  except CatchableError as e:
    raise newException(ToolError, "Tool execution failed: " & e.msg)
