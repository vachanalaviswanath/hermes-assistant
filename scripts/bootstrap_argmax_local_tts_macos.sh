#!/usr/bin/env bash
# ==========================================================================
# Bootstrap Argmax CLI local TTS support for Hermes on macOS.
#
# Reference flow from argmax-oss-swift:
#   - make setup
#   - make download-tts-model MODEL=<0.6b|1.7b>
#   - swift build -c release --product argmax-cli
#
# This helper clones/updates the repo, downloads the selected TTS model,
# builds argmax-cli, creates a stable symlink under $HERMES_HOME/bin, and
# prints the Hermes env exports needed to enable the runtime scaffold.
# ==========================================================================

set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
    echo "This bootstrap helper only supports macOS." >&2
    exit 1
fi

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
ARGMAX_REPO_URL="${ARGMAX_REPO_URL:-https://github.com/argmaxinc/argmax-oss-swift.git}"
INSTALL_DIR="${ARGMAX_INSTALL_DIR:-$HERMES_HOME/argmax-oss-swift}"
MODEL="${ARGMAX_TTS_MODEL:-0.6b}"
BUILD_CONFIG="${ARGMAX_BUILD_CONFIG:-release}"
CLI_LINK_PATH="${ARGMAX_TTS_CLI_LINK_PATH:-$HERMES_HOME/bin/argmax-cli}"
UPDATE_REPO=true
DOWNLOAD_MODEL=true

usage() {
    cat <<EOF
Usage: bootstrap_argmax_local_tts_macos.sh [options]

Options:
  --install-dir PATH       Clone/update Argmax OSS into PATH
  --model NAME             TTS model preset (0.6b or 1.7b; default: 0.6b)
  --build-config NAME      Swift build config (release or debug; default: release)
  --cli-link-path PATH     Symlink Hermes should use for argmax-cli
  --skip-model-download    Skip 'make download-tts-model'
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
export PATH="$(dirname "$CLI_LINK_PATH"):\$PATH"
export HERMES_SPEECH_TTS_PROVIDER=argmax_cli
export HERMES_SPEECH_TTS_ENABLED=1
export HERMES_SPEECH_TTS_CLI_PATH=$CLI_LINK_PATH
export HERMES_SPEECH_TTS_MODEL=$MODEL
export HERMES_SPEECH_TTS_OUTPUT_FORMAT=wav
export HERMES_SPEECH_TTS_DEFAULT_SPEAKER=aiden
export HERMES_SPEECH_TTS_DEFAULT_LANGUAGE=english
export HERMES_SPEECH_TTS_BOOTSTRAP_SCRIPT=scripts/bootstrap_argmax_local_tts_macos.sh
EOF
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
        --build-config)
            BUILD_CONFIG="$2"
            shift 2
            ;;
        --cli-link-path)
            CLI_LINK_PATH="$2"
            shift 2
            ;;
        --skip-model-download)
            DOWNLOAD_MODEL=false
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

case "$MODEL" in
    0.6b|1.7b) ;;
    *)
        echo "Unsupported TTS model: $MODEL (expected 0.6b or 1.7b)" >&2
        exit 1
        ;;
esac

case "$BUILD_CONFIG" in
    release|debug) ;;
    *)
        echo "Unsupported build config: $BUILD_CONFIG (expected release or debug)" >&2
        exit 1
        ;;
esac

command -v git >/dev/null 2>&1 || { echo "git is required" >&2; exit 1; }
command -v swift >/dev/null 2>&1 || { echo "swift is required (Xcode command line tools)" >&2; exit 1; }
command -v make >/dev/null 2>&1 || { echo "make is required" >&2; exit 1; }

if ! command -v git-lfs >/dev/null 2>&1; then
    warn "git-lfs is not installed. TTS model downloads may fail until it is installed."
    warn "Install it with: brew install git-lfs && git lfs install"
fi

mkdir -p "$HERMES_HOME" "$INSTALL_DIR" "$(dirname "$CLI_LINK_PATH")"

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
    log "Downloading TTS model '$MODEL'"
    make -C "$INSTALL_DIR" download-tts-model MODEL="$MODEL"
else
    warn "Skipping model download. Ensure the chosen model already exists locally."
fi

log "Building argmax-cli ($BUILD_CONFIG)"
(cd "$INSTALL_DIR" && swift build -c "$BUILD_CONFIG" --product argmax-cli)

CLI_BINARY=$(find "$INSTALL_DIR/.build" -path "*/$BUILD_CONFIG/argmax-cli" -type f | head -n 1)
if [ -z "$CLI_BINARY" ]; then
    echo "Unable to find built argmax-cli binary under $INSTALL_DIR/.build" >&2
    exit 1
fi

ln -sfn "$CLI_BINARY" "$CLI_LINK_PATH"
ok "argmax-cli is available at $CLI_LINK_PATH"
ok "Resolved binary: $CLI_BINARY"
print_env
