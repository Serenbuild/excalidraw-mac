#!/bin/bash
# Builds the debug app, starts it, and drives every MCP tool through
# `Excalidraw --mcp` the way an AI tool would (scripts/mcp_selftest.py).
# KEEP=1 keeps the scratch folder (saved drawing, exports, view.png).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${SKIP_BUILD:-}" != "1" ]]; then
  CONFIG=debug ARCHS="$(uname -m)" "$ROOT/scripts/build.sh" >/dev/null || exit 1
fi
APP="$ROOT/dist/debug.noindex/Excalidraw.app/Contents/MacOS/Excalidraw"

DATA="$(mktemp -d)"
WORK="$(mktemp -d)"
export EXCALIDRAW_DATA_DIR="$DATA"
# "Connect AI Tools" runs the real claude / codex / grok CLIs: give them a
# throwaway home so the real AI tool settings are never touched.
AGENT_HOME="$(mktemp -d)"
export EXCALIDRAW_AGENT_HOME="$AGENT_HOME"
"$APP" -ApplePersistenceIgnoreState YES >"$DATA/app.log" 2>&1 &
APP_PID=$!
for _ in $(seq 1 80); do
  [[ -S "$DATA/agent.sock" ]] && break
  sleep 0.25
done

python3 "$ROOT/scripts/mcp_selftest.py" "$APP" "$WORK"
STATUS=$?

grep "\[error\]" "$DATA/app.log"
kill "$APP_PID" 2>/dev/null
wait "$APP_PID" 2>/dev/null
rm -rf "$DATA" "$AGENT_HOME"
"$ROOT/scripts/unregister.sh" "$ROOT/dist/debug.noindex/Excalidraw.app"
if [[ "${KEEP:-}" == "1" ]]; then echo "scratch: $WORK"; else rm -rf "$WORK"; fi
exit "$STATUS"
