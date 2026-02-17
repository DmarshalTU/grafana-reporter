# Multi-stage Docker build for Nim MCP Server
#
# Stage 1 (builder): Compiles the Nim application with all dependencies
# Stage 2 (production): Creates a minimal runtime image with only the binary

# =============================================================================
# Stage 1: Builder
# =============================================================================
FROM nimlang/nim:2.2.0-alpine AS builder

# Install build dependencies for SQLite and OpenSSL
RUN apk add --no-cache sqlite-dev openssl-dev

WORKDIR /app

# Copy dependency and config files first for Docker layer caching
COPY mcp_server.nimble nim.cfg ./

# Copy source code
COPY src/ ./src/

# Build the application with release optimizations
RUN nimble build -y -d:release --opt:speed

# Strip the binary to reduce size
RUN strip mcp_server

# =============================================================================
# Stage 2: Production Runtime
# =============================================================================
FROM alpine:3.19

# Install runtime dependencies
# ca-certificates: HTTPS (Teams webhook)
# sqlite-libs: SQLite database
# libssl/libcrypto: OpenSSL for HTTPS
RUN apk add --no-cache ca-certificates sqlite-libs libssl3 libcrypto3

# Create non-root user for security
RUN addgroup -S mcpuser && adduser -S mcpuser -G mcpuser

WORKDIR /app

# Create data directory for SQLite database (mount PVC here)
RUN mkdir -p /data && chown mcpuser:mcpuser /data

# Copy compiled binary from builder
COPY --from=builder /app/mcp_server /app/mcp_server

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
ENV DB_PATH=/data/alerts.db
ENV REPORT_SCHEDULE_TIME=18:00

# Run the server
CMD ["./mcp_server"]
