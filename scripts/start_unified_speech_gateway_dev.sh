#!/usr/bin/env bash
set -euo pipefail

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
HERMES_RUNTIME_PROJECT="${HERMES_RUNTIME_PROJECT:-$HERMES_HOME/hermes-agent}"
HOST="${APPLE_RELAY_HOST:-127.0.0.1}"
PORT="${APPLE_RELAY_PORT:-8756}"
RELAY_LOG_PATH="${APPLE_RELAY_LOG_PATH:-$HERMES_HOME/logs/unified-speech-gateway-dev.log}"
PID_PATH="${APPLE_RELAY_PID_PATH:-$HERMES_HOME/unified-speech-gateway-dev.pid}"

mkdir -p "$HERMES_HOME" "$(dirname "$RELAY_LOG_PATH")"

if [ -f "$PID_PATH" ]; then
  existing_pid="$(cat "$PID_PATH" 2>/dev/null || true)"
  if [ -n "$existing_pid" ] && kill -0 "$existing_pid" >/dev/null 2>&1; then
    echo "→ Stopping existing relay process $existing_pid" >&2
    kill "$existing_pid" >/dev/null 2>&1 || true
    sleep 1
  fi
fi

export APPLE_RELAY_REQUIRE_AUTH="${APPLE_RELAY_REQUIRE_AUTH:-false}"
export APPLE_RELAY_KEY="${APPLE_RELAY_KEY:-}"
export APPLE_RELAY_HOST="$HOST"
export APPLE_RELAY_PORT="$PORT"
export HERMES_SPEECH_STT_PROVIDER="${HERMES_SPEECH_STT_PROVIDER:-argmax_oss}"
export HERMES_SPEECH_STT_ENABLED="${HERMES_SPEECH_STT_ENABLED:-1}"
export HERMES_SPEECH_STT_BASE_URL="${HERMES_SPEECH_STT_BASE_URL:-http://127.0.0.1:50060/v1}"
export HERMES_SPEECH_TTS_PROVIDER="${HERMES_SPEECH_TTS_PROVIDER:-placeholder}"
export HERMES_SPEECH_TTS_ENABLED="${HERMES_SPEECH_TTS_ENABLED:-0}"

echo "→ Starting apple_shortcut_relay.py on http://${HOST}:${PORT}" >&2
echo "→ Auth required: ${APPLE_RELAY_REQUIRE_AUTH}" >&2
echo "→ STT provider: ${HERMES_SPEECH_STT_PROVIDER} @ ${HERMES_SPEECH_STT_BASE_URL}" >&2
echo "→ TTS provider: ${HERMES_SPEECH_TTS_PROVIDER}" >&2

if [ -x "$HERMES_RUNTIME_PROJECT/.venv/bin/python" ]; then
  LAUNCH_CMD=("$HERMES_RUNTIME_PROJECT/.venv/bin/python" "scripts/apple_shortcut_relay.py")
elif command -v uv >/dev/null 2>&1; then
  LAUNCH_CMD=(uv run --project "$HERMES_RUNTIME_PROJECT" python3 "scripts/apple_shortcut_relay.py")
else
  LAUNCH_CMD=(python3 "scripts/apple_shortcut_relay.py")
fi

(
  cd "$(dirname "$0")/.."
  nohup env PYTHONPATH=. "${LAUNCH_CMD[@]}" >"$RELAY_LOG_PATH" 2>&1 &
  echo $! > "$PID_PATH"
)

echo "✓ Relay started with PID $(cat "$PID_PATH")" >&2
echo "✓ Logs: $RELAY_LOG_PATH" >&2
