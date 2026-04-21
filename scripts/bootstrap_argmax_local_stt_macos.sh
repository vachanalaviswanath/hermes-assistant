#!/usr/bin/env bash
# ==========================================================================
# Bootstrap Argmax OSS local STT server for Hermes on macOS.
#
# Official reference flow (Argmax OSS / WhisperKit):
#   - make setup
#   - make download-model MODEL=<model>
#   - make build-local-server
#   - BUILD_ALL=1 swift run argmax-cli serve --model <model>
#
# This helper clones/updates the repo, builds the local server, optionally
# downloads a model, and can start the server in the background.
# ==========================================================================

set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
    echo "This bootstrap helper only supports macOS." >&2
    exit 1
fi

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
ARGMAX_REPO_URL="${ARGMAX_REPO_URL:-https://github.com/argmaxinc/argmax-oss-swift.git}"
INSTALL_DIR="${ARGMAX_INSTALL_DIR:-$HERMES_HOME/argmax-oss-swift}"
MODEL="${ARGMAX_MODEL:-large-v3}"
HOST="${ARGMAX_HOST:-127.0.0.1}"
PORT="${ARGMAX_PORT:-50060}"
LOG_PATH="${ARGMAX_LOG_PATH:-$HERMES_HOME/logs/argmax-local-stt.log}"
PID_PATH="${ARGMAX_PID_PATH:-$HERMES_HOME/argmax-local-stt.pid}"
DOWNLOAD_MODEL=true
START_SERVER=true
UPDATE_REPO=true
BINARY_PATH=""

usage() {
    cat <<EOF
Usage: bootstrap_argmax_local_stt_macos.sh [options]

Options:
  --install-dir PATH       Clone/update Argmax OSS into PATH
  --model NAME             Model passed to argmax-cli serve (default: large-v3)
  --host HOST              Bind host for local server (default: 127.0.0.1)
  --port PORT              Bind port for local server (default: 50060)
  --log-path PATH          Write server logs to PATH
  --pid-path PATH          Write background server PID to PATH
  --skip-model-download    Skip 'make download-model'
  --no-start               Build only; do not start the local server
  --no-update              Do not git pull if the repo already exists
  --print-env              Print recommended Hermes env exports and exit
  -h, --help               Show this help
EOF
}

log() {
    printf '→ %s\n' "$*" >&2
}

ok() {
    printf '✓ %s\n' "$*" >&2
}

warn() {
    printf '⚠ %s\n' "$*" >&2
}

print_env() {
    cat <<EOF
export HERMES_SPEECH_STT_PROVIDER=argmax_oss
export HERMES_SPEECH_STT_ENABLED=1
export HERMES_SPEECH_STT_BASE_URL=http://${HOST}:${PORT}/v1
export HERMES_SPEECH_STT_TRANSCRIPTIONS_PATH=/audio/transcriptions
export HERMES_SPEECH_STT_FAST_MODEL=${MODEL}
export HERMES_SPEECH_STT_REFINED_MODEL=${MODEL}
export HERMES_SPEECH_STT_API_KEY=local
export HERMES_SPEECH_STT_BOOTSTRAP_SCRIPT=scripts/bootstrap_argmax_local_stt_macos.sh
EOF
}

resolve_binary_path() {
    if [ -x "$INSTALL_DIR/.build/release/argmax-cli" ]; then
        BINARY_PATH="$INSTALL_DIR/.build/release/argmax-cli"
        return 0
    fi

    if [ -x "$INSTALL_DIR/.build/arm64-apple-macosx/release/argmax-cli" ]; then
        BINARY_PATH="$INSTALL_DIR/.build/arm64-apple-macosx/release/argmax-cli"
        return 0
    fi

    return 1
}

while [ $# -gt 0 ]; do
    case "$1" in
        --install-dir)
            INSTALL_DIR="$2"
            shift 2
            ;;
        --model)
            MODEL="$2"
            shift 2
            ;;
        --host)
            HOST="$2"
            shift 2
            ;;
        --port)
            PORT="$2"
            shift 2
            ;;
        --log-path)
            LOG_PATH="$2"
            shift 2
            ;;
        --pid-path)
            PID_PATH="$2"
            shift 2
            ;;
        --skip-model-download)
            DOWNLOAD_MODEL=false
            shift
            ;;
        --no-start)
            START_SERVER=false
            shift
            ;;
        --no-update)
            UPDATE_REPO=false
            shift
            ;;
        --print-env)
            print_env
            exit 0
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

command -v git >/dev/null 2>&1 || { echo "git is required" >&2; exit 1; }
command -v swift >/dev/null 2>&1 || { echo "swift is required (Xcode command line tools)" >&2; exit 1; }
command -v make >/dev/null 2>&1 || { echo "make is required" >&2; exit 1; }

if ! command -v git-lfs >/dev/null 2>&1; then
    warn "git-lfs is not installed. Argmax model downloads may fail until it is installed."
    warn "Install it with: brew install git-lfs && git lfs install"
fi

mkdir -p "$HERMES_HOME" "$(dirname "$LOG_PATH")" "$(dirname "$PID_PATH")"

if [ -d "$INSTALL_DIR/.git" ]; then
    log "Using existing Argmax OSS checkout at $INSTALL_DIR"
    if [ "$UPDATE_REPO" = true ]; then
        git -C "$INSTALL_DIR" pull --ff-only
    fi
else
    log "Cloning Argmax OSS into $INSTALL_DIR"
    rm -rf "$INSTALL_DIR"
    git clone "$ARGMAX_REPO_URL" "$INSTALL_DIR"
fi

log "Running Argmax setup"
make -C "$INSTALL_DIR" setup

if [ "$DOWNLOAD_MODEL" = true ]; then
    log "Downloading model '$MODEL' via make download-model"
    make -C "$INSTALL_DIR" download-model MODEL="$MODEL"
else
    warn "Skipping model download. Ensure the chosen model is already available to argmax-cli."
fi

if resolve_binary_path; then
    ok "Reusing existing Argmax CLI binary at $BINARY_PATH"
else
    log "Building local server support"
    make -C "$INSTALL_DIR" build-local-server
    resolve_binary_path || {
        echo "Argmax CLI binary was not produced by build-local-server" >&2
        exit 1
    }
    ok "Argmax OSS local server build completed"
fi

if [ "$START_SERVER" != true ]; then
    print_env
    exit 0
fi

if [ -f "$PID_PATH" ]; then
    existing_pid=$(cat "$PID_PATH" 2>/dev/null || true)
    if [ -n "$existing_pid" ] && kill -0 "$existing_pid" >/dev/null 2>&1; then
        warn "Stopping existing argmax local STT process ($existing_pid)"
        kill "$existing_pid" >/dev/null 2>&1 || true
        sleep 1
    fi
fi

log "Starting Argmax OSS local server on http://${HOST}:${PORT}/v1"
(
    cd "$INSTALL_DIR"
    nohup env BUILD_ALL=1 "$BINARY_PATH" serve --host "$HOST" --port "$PORT" --model "$MODEL" \
        > "$LOG_PATH" 2>&1 &
    echo $! > "$PID_PATH"
)

ok "Argmax OSS local STT server started"
ok "PID: $(cat "$PID_PATH")"
ok "Logs: $LOG_PATH"
print_env
