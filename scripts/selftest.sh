#!/bin/bash
# Builds the debug app and runs its end-to-end self-test.
# Windows will briefly appear on screen while it drives the editor.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${SKIP_BUILD:-}" != "1" ]]; then
  CONFIG=debug ARCHS="$(uname -m)" "$ROOT/scripts/build.sh" >/dev/null || exit 1
fi

DATA="$(mktemp -d)"
LOG="$DATA/selftest.log"
EXCALIDRAW_SELFTEST=1 EXCALIDRAW_DATA_DIR="$DATA" EXCALIDRAW_SNAPSHOT="${SNAPSHOT:-}" \
  "$ROOT/dist/debug.noindex/Excalidraw.app/Contents/MacOS/Excalidraw" \
  -ApplePersistenceIgnoreState YES >"$LOG" 2>&1 &
PID=$!
( sleep "${TIMEOUT:-180}"; kill "$PID" 2>/dev/null && echo "TIMEOUT" >>"$LOG" ) &
WATCHDOG=$!
wait "$PID"
STATUS=$?
kill "$WATCHDOG" 2>/dev/null

grep -E "PASS|FAIL|SELFTEST|TIMEOUT|\[error\]" "$LOG"
rm -rf "$DATA"
"$ROOT/scripts/unregister.sh" "$ROOT/dist/debug.noindex/Excalidraw.app"
exit "$STATUS"
