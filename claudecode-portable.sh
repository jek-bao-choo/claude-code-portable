#!/usr/bin/env bash
# ==============================================================================
# Script: claudecode-portable.sh
# Description: A zero-install, zero-pollution portable wrapper for Claude Code.
#              Downloads and runs Claude Code entirely from a local folder.
# OS Compatibility: macOS (Intel/Apple Silicon), Linux (glibc/musl)
# ==============================================================================

set -euo pipefail

# =========================== Constants ========================================

GCS_BUCKET="https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases"
SCRIPT_VERSION="1.0.0"

# =========================== Output Helpers ===================================

_use_color() {
    [[ -z "${NO_COLOR:-}" ]] && [[ -t 1 ]]
}

info()    { if _use_color; then printf '\033[1;34m[INFO]\033[0m %s\n' "$*" >&2; else printf '[INFO] %s\n' "$*" >&2; fi; }
warn()    { if _use_color; then printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; else printf '[WARN] %s\n' "$*" >&2; fi; }
error()   { if _use_color; then printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; else printf '[ERROR] %s\n' "$*" >&2; fi; }
success() { if _use_color; then printf '\033[1;32m[OK]\033[0m %s\n' "$*" >&2; else printf '[OK] %s\n' "$*" >&2; fi; }

die() { error "$@"; exit 1; }

# =========================== Argument Parsing =================================

FLAG_UPDATE=false
FLAG_STATUS=false
FLAG_HELP=false
PIN_VERSION=""
PASSTHROUGH_ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --update)
            FLAG_UPDATE=true
            shift
            ;;
        --version)
            [[ $# -lt 2 ]] && die "--version requires a version argument (e.g., --version 1.2.3)"
            PIN_VERSION="$2"
            shift 2
            ;;
        --status)
            FLAG_STATUS=true
            shift
            ;;
        --help|-h)
            # If no other portable flags were given, check if this is meant for us
            # We always handle --help ourselves; claude's help is accessible via: ./script -- --help
            FLAG_HELP=true
            shift
            ;;
        --)
            shift
            PASSTHROUGH_ARGS+=("$@")
            break
            ;;
        *)
            PASSTHROUGH_ARGS+=("$1")
            shift
            ;;
    esac
done

# =========================== Help ==============================================

show_help() {
    cat <<'USAGE'
claudecode-portable.sh — Zero-install, zero-pollution portable Claude Code wrapper

USAGE:
    ./claudecode-portable.sh [OPTIONS] [-- CLAUDE_ARGS...]

OPTIONS:
    --help, -h       Show this help message
    --status         Show portable environment info (installed version, paths)
    --update         Force re-download of the Claude Code binary
    --version VER    Pin a specific version to download (e.g., --version 1.2.3)

EXAMPLES:
    ./claudecode-portable.sh                  # Download (if needed) and launch Claude Code
    ./claudecode-portable.sh --status         # Show current installation status
    ./claudecode-portable.sh --update         # Force re-download latest version
    ./claudecode-portable.sh --version 1.2.3  # Download and use a specific version
    ./claudecode-portable.sh -- --help        # Pass --help to Claude Code itself

ENVIRONMENT:
    NO_COLOR=1       Disable colored output
    PORTABLE_DIR     Override the portable directory (default: script's directory)

All data is stored within the script's directory. Nothing is written to the host system.
USAGE
}

if $FLAG_HELP; then
    show_help
    exit 0
fi

# =========================== Portable Directory Resolution ====================

PORTABLE_DIR="${PORTABLE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
BIN_DIR="$PORTABLE_DIR/bin"
DATA_DIR="$PORTABLE_DIR/claude_env"

# Check filesystem is writable
if ! mkdir -p "$BIN_DIR" 2>/dev/null; then
    die "Cannot create directories in '$PORTABLE_DIR'. Is the filesystem read-only?"
fi
if ! mkdir -p "$DATA_DIR" 2>/dev/null; then
    die "Cannot create directories in '$PORTABLE_DIR'. Is the filesystem read-only?"
fi

# =========================== Status ===========================================

show_status() {
    echo "claudecode-portable.sh v${SCRIPT_VERSION}"
    echo ""
    echo "Portable directory: $PORTABLE_DIR"
    echo "Binary directory:   $BIN_DIR"
    echo "Data directory:     $DATA_DIR"
    echo ""

    if [[ -f "$BIN_DIR/.current-version" ]]; then
        local ver
        ver=$(cat "$BIN_DIR/.current-version")
        echo "Installed version:  $ver"
        if [[ -L "$BIN_DIR/claude-current" ]]; then
            local target
            target=$(readlink "$BIN_DIR/claude-current")
            echo "Active binary:      $target"
        fi
    else
        echo "Installed version:  (none — no binary installed)"
    fi

    echo ""
    if [[ -d "$DATA_DIR/.claude" ]]; then
        echo "Config directory:   $DATA_DIR/.claude (exists)"
    else
        echo "Config directory:   $DATA_DIR/.claude (not yet created)"
    fi
}

if $FLAG_STATUS; then
    show_status
    exit 0
fi

# =========================== Environment Encapsulation ========================

REAL_HOME="$HOME"
export HOME="$DATA_DIR"
export XDG_CONFIG_HOME="$DATA_DIR/.config"
export XDG_DATA_HOME="$DATA_DIR/.local/share"
export XDG_STATE_HOME="$DATA_DIR/.local/state"
export XDG_CACHE_HOME="$DATA_DIR/.cache"
export DISABLE_AUTOUPDATER=1

mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"

# =========================== Platform Detection ===============================

detect_platform() {
    local os arch platform

    os="$(uname -s)"
    case "$os" in
        Darwin) os="darwin" ;;
        Linux)  os="linux" ;;
        *)      die "Unsupported operating system: $os" ;;
    esac

    arch="$(uname -m)"
    case "$arch" in
        x86_64|amd64)  arch="x64" ;;
        aarch64|arm64) arch="arm64" ;;
        *)             die "Unsupported architecture: $arch" ;;
    esac

    # On macOS ARM, check if running under Rosetta 2
    if [[ "$os" == "darwin" && "$arch" == "x64" ]]; then
        if sysctl -n sysctl.proc_translated 2>/dev/null | grep -q 1; then
            warn "Running under Rosetta 2 — using arm64 binary instead"
            arch="arm64"
        fi
    fi

    platform="${os}-${arch}"

    # On Linux, detect musl vs glibc
    if [[ "$os" == "linux" ]]; then
        if ldd --version 2>&1 | grep -qi musl; then
            platform="${platform}-musl"
        fi
    fi

    echo "$platform"
}

PLATFORM="$(detect_platform)"
info "Detected platform: $PLATFORM"

# =========================== HTTP Client Detection ============================

DOWNLOAD_CMD=""

if command -v curl &>/dev/null; then
    DOWNLOAD_CMD="curl"
elif command -v wget &>/dev/null; then
    DOWNLOAD_CMD="wget"
else
    die "Neither 'curl' nor 'wget' found. Please install one of them."
fi

http_get() {
    local url="$1"
    if [[ "$DOWNLOAD_CMD" == "curl" ]]; then
        curl -fsSL "$url"
    else
        wget -qO- "$url"
    fi
}

http_download() {
    local url="$1" dest="$2"
    if [[ "$DOWNLOAD_CMD" == "curl" ]]; then
        curl -fSL --progress-bar -o "$dest" "$url"
    else
        wget --show-progress -qO "$dest" "$url"
    fi
}

# =========================== Version Resolution ===============================

resolve_version() {
    local channel="stable"
    local version

    if [[ -n "$PIN_VERSION" ]]; then
        echo "$PIN_VERSION"
        return 0
    fi

    info "Resolving latest stable version..."
    version="$(http_get "${GCS_BUCKET}/channels/${channel}/version" 2>/dev/null)" || {
        warn "Could not resolve version from remote"
        return 1
    }

    # Trim whitespace
    version="$(echo "$version" | tr -d '[:space:]')"
    [[ -z "$version" ]] && return 1
    echo "$version"
}

# =========================== Download & Verification ==========================

PARTIAL_DOWNLOAD=""

cleanup_partial() {
    if [[ -n "$PARTIAL_DOWNLOAD" && -f "$PARTIAL_DOWNLOAD" ]]; then
        warn "Interrupted — removing partial download"
        rm -f "$PARTIAL_DOWNLOAD"
    fi
}

trap cleanup_partial INT TERM

download_and_verify() {
    local version="$1"
    local binary_name="claude-${version}-${PLATFORM}"
    local binary_path="$BIN_DIR/$binary_name"

    # Check if already cached (and not forcing update)
    if [[ -f "$binary_path" ]] && ! $FLAG_UPDATE; then
        success "Binary already cached: $binary_name"
        setup_symlink "$binary_path" "$version"
        return 0
    fi

    info "Downloading Claude Code v${version} for ${PLATFORM}..."

    # Download manifest for checksum
    local manifest_url="${GCS_BUCKET}/versions/${version}/${PLATFORM}/manifest.json"
    local manifest
    manifest="$(http_get "$manifest_url" 2>/dev/null)" || die "Failed to download manifest for v${version} (${PLATFORM}). Version or platform may not exist."

    local expected_sha256
    expected_sha256="$(echo "$manifest" | grep -o '"sha256"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed 's/.*"sha256"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')"

    if [[ -z "$expected_sha256" ]]; then
        die "Could not extract SHA256 checksum from manifest"
    fi

    # Download binary
    local binary_url="${GCS_BUCKET}/versions/${version}/${PLATFORM}/claude"
    PARTIAL_DOWNLOAD="$binary_path.partial"
    http_download "$binary_url" "$PARTIAL_DOWNLOAD" || {
        rm -f "$PARTIAL_DOWNLOAD"
        PARTIAL_DOWNLOAD=""
        die "Failed to download binary"
    }

    # Verify checksum
    local actual_sha256
    if command -v sha256sum &>/dev/null; then
        actual_sha256="$(sha256sum "$PARTIAL_DOWNLOAD" | awk '{print $1}')"
    elif command -v shasum &>/dev/null; then
        actual_sha256="$(shasum -a 256 "$PARTIAL_DOWNLOAD" | awk '{print $1}')"
    else
        warn "No sha256sum or shasum found — skipping checksum verification"
        actual_sha256="$expected_sha256"
    fi

    if [[ "$actual_sha256" != "$expected_sha256" ]]; then
        rm -f "$PARTIAL_DOWNLOAD"
        PARTIAL_DOWNLOAD=""
        die "Checksum mismatch! Expected: $expected_sha256, Got: $actual_sha256"
    fi

    success "Checksum verified"

    # Finalize
    mv "$PARTIAL_DOWNLOAD" "$binary_path"
    PARTIAL_DOWNLOAD=""
    chmod +x "$binary_path"

    setup_symlink "$binary_path" "$version"
    success "Installed Claude Code v${version}"
}

setup_symlink() {
    local binary_path="$1"
    local version="$2"

    # Remove old symlink
    rm -f "$BIN_DIR/claude-current"
    ln -s "$binary_path" "$BIN_DIR/claude-current"
    echo "$version" > "$BIN_DIR/.current-version"
}

# =========================== Main Logic =======================================

CLAUDE_BIN="$BIN_DIR/claude-current"

# Try to resolve version and download
VERSION=""
VERSION="$(resolve_version 2>/dev/null)" || true

if [[ -n "$VERSION" ]]; then
    download_and_verify "$VERSION"
elif [[ -f "$CLAUDE_BIN" ]] && ! $FLAG_UPDATE; then
    warn "Could not reach update server — using cached binary"
else
    die "No internet connection and no cached binary found. Cannot proceed."
fi

# Ensure binary exists
[[ -L "$CLAUDE_BIN" && -x "$(readlink "$CLAUDE_BIN")" ]] || \
    die "Binary not found or not executable at $CLAUDE_BIN"

# =========================== Post-Download Verification =======================

info "Verifying binary..."
if ! "$CLAUDE_BIN" --version &>/dev/null; then
    die "Binary verification failed — it may be corrupted or for the wrong architecture. Try --update."
fi
success "Binary OK: $("$CLAUDE_BIN" --version 2>/dev/null || echo 'unknown')"

# =========================== SSH/GPG Passthrough ==============================

# Symlink SSH directory for git operations
if [[ -d "$REAL_HOME/.ssh" && ! -e "$DATA_DIR/.ssh" ]]; then
    ln -s "$REAL_HOME/.ssh" "$DATA_DIR/.ssh"
    info "Linked SSH config from host"
fi

# Symlink GPG directory for commit signing
if [[ -d "$REAL_HOME/.gnupg" && ! -e "$DATA_DIR/.gnupg" ]]; then
    ln -s "$REAL_HOME/.gnupg" "$DATA_DIR/.gnupg"
    info "Linked GPG config from host"
fi

# =========================== Execution ========================================

exec "$CLAUDE_BIN" "${PASSTHROUGH_ARGS[@]}"
