#!/usr/bin/env bash
# Starts the shared memory server and registers it with Claude Code and Antigravity. Safe to rerun.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="$HOME/.config/mcp-memory/env"
URL="http://127.0.0.1:${MEMORY_PORT:-8000}/mcp"
DOCKER_UID="$(id -u)"
DOCKER_GID="$(id -g)"
export DOCKER_UID DOCKER_GID

if [ ! -s "$ENV_FILE" ]; then
    install -d -m 700 "$(dirname "$ENV_FILE")"
    key="$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
    (umask 077 && printf 'MCP_API_KEY=%s\n' "$key" >"$ENV_FILE")
fi
key="$(sed -n 's/^MCP_API_KEY=//p' "$ENV_FILE")"

docker volume inspect dotfiles-memory_data-state &>/dev/null || docker volume create \
    --label local.repo=non7top/dotfiles-personal \
    --label "local.purpose=shared agent memory database" \
    --label local.lifecycle=state dotfiles-memory_data-state >/dev/null

docker compose -f "$DIR/docker-compose.yml" up -d --build

# first start downloads the embedding model
for _ in $(seq 90); do
    curl -s -o /dev/null -m 2 "$URL" && break
    sleep 2
done
curl -sS -o /dev/null -m 5 "$URL"

if command -v claude &>/dev/null; then
    claude mcp remove --scope user memory &>/dev/null || true
    claude mcp add --scope user --transport http memory "$URL" --header "Authorization: Bearer $key" >/dev/null
    echo "registered with Claude Code"
fi

if command -v agy &>/dev/null; then
    agy mcp add --header "Authorization: Bearer $key" memory "$URL" >/dev/null
    chmod 600 "$HOME/.gemini/config/mcp_config.json"
    echo "registered with Antigravity"
fi
