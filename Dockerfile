# Multi-stage Docker build for Nim MCP Server
#
# Stage 1 (builder): Compiles the Nim application with all dependencies
# Stage 2 (production): Creates a minimal runtime image with only the binary

# =============================================================================
# Stage 1: Builder
# =============================================================================
FROM nimlang/nim:2.2.0-alpine AS builder

WORKDIR /app

# Copy dependency and config files first for Docker layer caching
COPY mcp_server.nimble nim.cfg ./

# Copy source code and tool configuration
COPY src/ ./src/
COPY kmcp.yaml ./

# Build the application with release optimizations
# --opt:speed enables maximum optimization
# --passL:-static produces a fully static binary (musl-based on Alpine)
RUN nimble build -y -d:release --opt:speed

# Strip the binary to reduce size
RUN strip mcp_server

# =============================================================================
# Stage 2: Production Runtime
# =============================================================================
FROM alpine:3.19

# Install only runtime dependencies
# ca-certificates needed for HTTPS if tools make external API calls
RUN apk add --no-cache ca-certificates

# Create non-root user for security
RUN addgroup -S mcpuser && adduser -S mcpuser -G mcpuser

WORKDIR /app

# Copy compiled binary and configuration from builder
COPY --from=builder /app/mcp_server /app/mcp_server
COPY --from=builder /app/kmcp.yaml /app/kmcp.yaml

# Change ownership to non-root user
RUN chown -R mcpuser:mcpuser /app

# Switch to non-root user
USER mcpuser

# Expose port for HTTP transport mode
EXPOSE 3000

# Health check: verify /health endpoint responds with "ok"
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD wget -qO- http://localhost:3000/health | grep -q "ok" || exit 1

# Default environment variables
ENV MCP_TRANSPORT_MODE=http
ENV HOST=0.0.0.0
ENV PORT=3000

# Run the server
CMD ["./mcp_server"]
