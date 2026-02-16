# Nim MCP Server Template

A production-ready [Model Context Protocol (MCP)](https://modelcontextprotocol.io/) server template built with **Nim** using only the standard library. Supports both STDIO and HTTP transports with a modular tool system.

## Features

- **Dual Transport**: STDIO (for MCP Inspector) and HTTP (for production)
- **Pure Nim**: No external dependencies — uses only Nim's standard library
- **Modular Tools**: Easy-to-extend tool registration system
- **JSON-RPC 2.0**: Full protocol compliance
- **Docker Ready**: Multi-stage Alpine build (~10MB image)
- **Kubernetes Ready**: Helm chart included
- **Security**: Non-root container, security headers, CORS support

## Project Structure

```
├── src/
│   ├── mcp_server.nim              # Entry point - transport mode selection
│   ├── core/
│   │   ├── protocol.nim            # JSON-RPC 2.0 types and serialization
│   │   ├── handlers.nim            # MCP method handlers (initialize, tools/*)
│   │   ├── transport_stdio.nim     # STDIO transport implementation
│   │   ├── transport_http.nim      # HTTP transport (asynchttpserver)
│   │   └── utils.nim               # Configuration and environment helpers
│   └── tools/
│       ├── registry.nim            # Tool registry and handler types
│       └── echo.nim                # Example echo tool
├── helm/
│   └── mcp-server/                 # Kubernetes Helm chart
├── mcp_server.nimble               # Nimble package definition
├── nim.cfg                         # Compiler configuration
├── kmcp.yaml                       # Tool configuration
├── Dockerfile                      # Multi-stage Docker build
└── README.md
```

## Quick Start

### Prerequisites

- [Nim](https://nim-lang.org/) >= 2.0.0
- [Nimble](https://github.com/nim-lang/nimble) (comes with Nim)

### Build & Run

```bash
# Build
nimble build

# Run in STDIO mode (for MCP Inspector)
MCP_TRANSPORT_MODE=stdio ./mcp_server

# Run in HTTP mode
MCP_TRANSPORT_MODE=http PORT=3000 ./mcp_server

# Run both transports simultaneously (default)
./mcp_server
```

### Docker

```bash
# Build image
docker build -t nim-mcp-server .

# Run in HTTP mode
docker run -p 3000:3000 nim-mcp-server

# Run with custom configuration
docker run -p 8080:8080 \
  -e SERVER_NAME=my-server \
  -e PORT=8080 \
  nim-mcp-server
```

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `SERVER_NAME` | `mcp-server` | Server name in MCP responses |
| `SERVER_VERSION` | `0.1.0` | Server version string |
| `MCP_TRANSPORT_MODE` | `both` | Transport: `stdio`, `http`, or `both` |
| `HOST` | `0.0.0.0` | HTTP bind address |
| `PORT` | `3000` | HTTP port number |

## HTTP Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `POST` | `/mcp` | Main MCP JSON-RPC 2.0 endpoint |
| `POST` | `/` | Alternative MCP endpoint |
| `GET` | `/health` | Health check |
| `GET` | `/metrics` | Request counter |
| `GET/POST/DELETE` | `/sse` | Streamable HTTP (SSE-compatible) |
| `GET` | `/tools/sse` | Legacy tools discovery |

## Testing

### Health Check

```bash
curl http://localhost:3000/health
```

### MCP Initialize

```bash
curl -X POST http://localhost:3000/mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}'
```

### List Tools

```bash
curl -X POST http://localhost:3000/mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'
```

### Call Echo Tool

```bash
curl -X POST http://localhost:3000/mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"echo","arguments":{"message":"Hello, MCP!"}}}'
```

### STDIO Mode (with MCP Inspector)

```bash
echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' | \
  MCP_TRANSPORT_MODE=stdio ./mcp_server
```

## Adding New Tools

1. Create a new file in `src/tools/` (e.g., `weather.nim`):

```nim
import std/json
import registry
import ../core/[protocol, utils]

proc registerWeather*(reg: ToolRegistry) =
  let tool = MCPTool(
    name: "weather",
    description: "Get weather for a location.",
    inputSchema: %*{
      "type": "object",
      "properties": {
        "location": {
          "type": "string",
          "description": "City name"
        }
      },
      "required": ["location"]
    }
  )

  proc handler(args: JsonNode): JsonNode {.closure, gcsafe.} =
    let location = args{"location"}.getStr("")
    if location.len == 0:
      raise newException(ToolError, "Missing required parameter: location")
    # Your tool logic here
    return %*{"temperature": "72°F", "location": location}

  reg.register(tool, handler)
```

2. Register it in `src/mcp_server.nim`:

```nim
import tools/[registry, echo, weather]

proc initializeTools(): ToolRegistry =
  result = newToolRegistry()
  registerEcho(result)
  registerWeather(result)  # Add this line
```

3. Optionally add configuration in `kmcp.yaml`:

```yaml
tools:
  echo:
    prefix: "Echo: "
  weather:
    api_key_env: "WEATHER_API_KEY"
```

## Tool Configuration

Tools can read configuration from `kmcp.yaml` using the `getToolConfig` helper:

```nim
import ../core/utils

let config = getToolConfig("my_tool")
let apiKey = config{"api_key"}.getStr("")
```

## Architecture

### Transport Modes

- **STDIO**: Line-based JSON-RPC over stdin/stdout. Blocking I/O, one request at a time. Used for MCP Inspector and local development.
- **HTTP**: Async HTTP server using `std/asynchttpserver`. Concurrent request handling via Nim's async/await event loop.
- **Both**: STDIO runs in a background thread while HTTP runs in the main thread's async event loop.

### MCP Protocol

Implements MCP protocol version `2024-11-05` with JSON-RPC 2.0:

- `initialize` → Returns protocol version, capabilities, server info
- `tools/list` → Returns all registered tools with schemas
- `tools/call` → Executes a tool and returns content response

### Nim Standard Library Modules Used

| Module | Purpose |
|--------|---------|
| `std/json` | JSON parsing and generation |
| `std/asynchttpserver` | HTTP server |
| `std/asyncdispatch` | Async event loop |
| `std/tables` | Tool handler lookup |
| `std/options` | Optional error field |
| `std/os` | Environment variables |
| `std/strutils` | String operations |
| `std/strformat` | String interpolation |

## Kubernetes Deployment

```bash
# Install with Helm
helm install mcp-server ./helm/mcp-server

# With custom values
helm install mcp-server ./helm/mcp-server \
  --set mcp.serverName=my-server \
  --set replicaCount=5
```

## License

MIT License - see [LICENSE](LICENSE) for details.
