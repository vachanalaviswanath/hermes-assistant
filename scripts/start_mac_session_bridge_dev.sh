#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "⚠ start_mac_session_bridge_dev.sh is deprecated for V1." >&2
echo "⚠ The desk assistant should now use the unified Mac service on :8756." >&2
echo "→ Delegating to start_unified_speech_gateway_dev.sh" >&2

exec "$SCRIPT_DIR/start_unified_speech_gateway_dev.sh"
