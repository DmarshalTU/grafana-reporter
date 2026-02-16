## JSON-RPC 2.0 Protocol Types for MCP
##
## Defines the core data structures for the Model Context Protocol,
## following the JSON-RPC 2.0 specification. Includes request/response
## types, error structures, tool definitions, and serialization helpers.

import std/[json, options]

type
  MCPRequest* = object
    ## JSON-RPC 2.0 request structure.
    ## All MCP requests follow this format. The `id` field is nil/JNull
    ## for notifications (one-way messages that don't expect a response).
    jsonrpc*: string
    id*: JsonNode
    `method`*: string
    params*: JsonNode

  MCPError* = object
    ## JSON-RPC 2.0 error structure.
    ## Contains a numeric error code, human-readable message, and
    ## optional additional data for debugging.
    code*: int
    message*: string
    data*: JsonNode

  MCPResponse* = object
    ## JSON-RPC 2.0 response structure.
    ## Contains either a result (on success) or an error (on failure),
    ## never both.
    jsonrpc*: string
    id*: JsonNode
    result*: JsonNode
    error*: Option[MCPError]

  MCPTool* = object
    ## MCP tool definition.
    ## Each tool has a unique name, description, and JSON Schema
    ## defining its input parameters.
    name*: string
    description*: string
    inputSchema*: JsonNode

  AppState* = object
    ## Server metadata shared across request handlers.
    serverName*: string
    serverVersion*: string

const
  JsonRpcVersion* = "2.0"
  McpProtocolVersion* = "2024-11-05"

  # JSON-RPC 2.0 standard error codes
  ParseErrorCode* = -32700
  InvalidRequestCode* = -32600
  MethodNotFoundCode* = -32601
  InvalidParamsCode* = -32602
  InternalErrorCode* = -32603


proc parseMCPRequest*(jsonStr: string): MCPRequest =
  ## Parse a JSON string into an MCPRequest.
  ## Raises JsonParsingError on invalid JSON, KeyError on missing fields.
  let j = parseJson(jsonStr)
  result.jsonrpc = j["jsonrpc"].getStr()
  result.id = if j.hasKey("id"): j["id"] else: newJNull()
  result.`method` = j["method"].getStr()
  result.params = if j.hasKey("params"): j["params"] else: nil


proc toJson*(resp: MCPResponse): JsonNode =
  ## Serialize an MCPResponse to a JsonNode.
  ## Follows JSON-RPC 2.0 rules: result and error are mutually exclusive,
  ## and fields with nil values are omitted (except id).
  result = newJObject()
  result["jsonrpc"] = %resp.jsonrpc
  result["id"] = if resp.id != nil: resp.id else: newJNull()
  if resp.result != nil:
    result["result"] = resp.result
  if resp.error.isSome:
    let err = resp.error.get()
    var errNode = %*{"code": err.code, "message": err.message}
    if err.data != nil:
      errNode["data"] = err.data
    result["error"] = errNode


proc makeResponse*(id: JsonNode, resultVal: JsonNode): MCPResponse =
  ## Create a successful JSON-RPC 2.0 response.
  MCPResponse(
    jsonrpc: JsonRpcVersion,
    id: id,
    result: resultVal,
    error: none(MCPError)
  )


proc makeErrorResponse*(id: JsonNode, code: int, message: string,
    data: JsonNode = nil): MCPResponse =
  ## Create an error JSON-RPC 2.0 response.
  MCPResponse(
    jsonrpc: JsonRpcVersion,
    id: id,
    result: nil,
    error: some(MCPError(code: code, message: message, data: data))
  )
