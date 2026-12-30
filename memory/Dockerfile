FROM python:3.13-slim

LABEL local.repo="non7top/dotfiles-personal" local.purpose="shared agent memory server" local.lifecycle="disposable"

RUN pip install --no-cache-dir "mcp-memory-service[sqlite]==14.2.0"

# mode 1777 so named volumes are writable by the host uid
RUN mkdir -p /data /cache && chmod 1777 /data /cache
ENV HOME=/cache MCP_MEMORY_BASE_DIR=/data

CMD ["memory", "server", "--http"]
