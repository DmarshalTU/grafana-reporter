## Utility Functions for Configuration and Environment Management
##
## Provides functions for loading configuration from YAML files and
## accessing environment variables. Configuration is organized hierarchically
## with tool-specific sections under the "tools" key.

import std/[json, os, strutils]


proc loadConfig*(): JsonNode =
  ## Load configuration from kmcp.yaml.
  ##
  ## Implements a basic YAML parser sufficient for the kmcp.yaml format.
  ## For production use with complex YAML, consider a proper YAML library
  ## from nimble (e.g., nimyaml).
  ##
  ## Expected format:
  ##   name: mcp-server
  ##   tools:
  ##     echo:
  ##       prefix: "Echo: "
  let configPath = "kmcp.yaml"
  if not fileExists(configPath):
    return %*{}

  try:
    result = newJObject()
    var tools = newJObject()
    var currentTool = ""
    var inTools = false

    for rawLine in readFile(configPath).splitLines():
      let stripped = rawLine.strip()
      if stripped.len == 0 or stripped.startsWith("#"):
        continue

      # Count leading spaces for indentation level
      var spaces = 0
      for ch in rawLine:
        if ch == ' ': inc spaces
        else: break

      let colonIdx = stripped.find(':')
      if colonIdx < 0:
        continue

      let key = stripped[0 ..< colonIdx].strip()
      let rawVal = if colonIdx + 1 < stripped.len:
                     stripped[colonIdx + 1 .. ^1].strip()
                   else: ""
      let val = rawVal.strip(chars = {'"', '\''})

      if spaces == 0:
        # Top-level key
        if val.len > 0:
          result[key] = %val
        elif key == "tools":
          inTools = true
      elif spaces == 2 and inTools:
        # Tool name (under tools:)
        currentTool = key
        if val.len > 0:
          tools[currentTool] = %val
        else:
          tools[currentTool] = newJObject()
      elif spaces >= 4 and inTools and currentTool.len > 0:
        # Tool property
        if not tools.hasKey(currentTool) or tools[currentTool].kind != JObject:
          tools[currentTool] = newJObject()
        tools[currentTool][key] = %val

    if inTools:
      result["tools"] = tools
  except CatchableError:
    result = %*{}


proc getToolConfig*(toolName: string): JsonNode =
  ## Get configuration for a specific tool from kmcp.yaml.
  ##
  ## Navigates config -> tools -> toolName and returns the tool's
  ## configuration object. Returns empty object if not found.
  let config = loadConfig()
  if config.hasKey("tools") and config["tools"].hasKey(toolName):
    return config["tools"][toolName]
  return newJObject()


proc getEnvVar*(key: string, default: string = ""): string =
  ## Get environment variable with a default fallback.
  ##
  ## Useful for configuration values that may be provided via
  ## environment variables (e.g., API keys, service URLs).
  getEnv(key, default)
