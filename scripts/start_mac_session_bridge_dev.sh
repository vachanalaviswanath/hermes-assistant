#!/usr/bin/env bash
set -euo pipefail

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
HERMES_RUNTIME_PROJECT="${HERMES_RUNTIME_PROJECT:-$HERMES_HOME/hermes-agent}"
HOST="${HERMES_ASSISTANT_BRIDGE_HOST:-${APPLE_RELAY_HOST:-127.0.0.1}}"
PORT="${HERMES_ASSISTANT_BRIDGE_PORT:-8766}"
BRIDGE_LOG_PATH="${HERMES_ASSISTANT_BRIDGE_LOG_PATH:-$HERMES_HOME/logs/mac-session-bridge.log}"
PID_PATH="${HERMES_ASSISTANT_BRIDGE_PID_PATH:-$HERMES_HOME/mac-session-bridge.pid}"

mkdir -p "$HERMES_HOME" "$(dirname "$BRIDGE_LOG_PATH")"

if [ -f "$PID_PATH" ]; then
  existing_pid="$(cat "$PID_PATH" 2>/dev/null || true)"
  if [ -n "$existing_pid" ] && kill -0 "$existing_pid" >/dev/null 2>&1; then
    echo "→ Stopping existing bridge process $existing_pid" >&2
    kill "$existing_pid" >/dev/null 2>&1 || true
    sleep 1
  fi
fi

export HERMES_ASSISTANT_BRIDGE_HOST="$HOST"
export HERMES_ASSISTANT_BRIDGE_PORT="$PORT"

echo "→ Starting mac_session_bridge.py on http://${HOST}:${PORT}" >&2

if [ -x "$HERMES_RUNTIME_PROJECT/.venv/bin/python" ]; then
  LAUNCH_CMD=("$HERMES_RUNTIME_PROJECT/.venv/bin/python" "scripts/mac_session_bridge.py")
elif command -v uv >/dev/null 2>&1; then
  LAUNCH_CMD=(uv run --project "$HERMES_RUNTIME_PROJECT" python3 "scripts/mac_session_bridge.py")
else
  LAUNCH_CMD=(python3 "scripts/mac_session_bridge.py")
fi

(
  cd "$(dirname "$0")/.."
  nohup env PYTHONPATH=. "${LAUNCH_CMD[@]}" >"$BRIDGE_LOG_PATH" 2>&1 &
  echo $! > "$PID_PATH"
)

echo "✓ Bridge started with PID $(cat "$PID_PATH")" >&2
echo "✓ Logs: $BRIDGE_LOG_PATH" >&2
