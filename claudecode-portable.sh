#!/usr/bin/env bash
# ==============================================================================
# Script: claudecode-portable.sh
# Description: A zero-install, zero-pollution portable wrapper for Claude Code.
#              Runs Claude Code via npx entirely from a local folder.
# Prerequisites: Node.js >= 18, npx
# OS Compatibility: macOS, Linux
# ==============================================================================

set -euo pipefail

# =========================== Constants ========================================

SCRIPT_VERSION="1.1.0"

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

PREREQUISITES:
    Node.js >= 18 and npx must be available on PATH.

USAGE:
    ./claudecode-portable.sh [OPTIONS] [-- CLAUDE_ARGS...]

OPTIONS:
    --help, -h       Show this help message
    --status         Show portable environment info (node version, cache, paths)
    --update         Clear npx cache for Claude Code and re-download on next run
    --version VER    Pin a specific npm version (e.g., --version 1.2.3)

EXAMPLES:
    ./claudecode-portable.sh                  # Launch Claude Code via npx
    ./claudecode-portable.sh --status         # Show current environment status
    ./claudecode-portable.sh --update         # Clear cached package, re-download
    ./claudecode-portable.sh --version 1.2.3  # Use a specific version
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

# =========================== Dependency Check =================================

command -v node &>/dev/null || die "node is required but not found. Install Node.js >= 18."
NODE_MAJOR=$(node -e 'console.log(process.versions.node.split(".")[0])')
[[ "$NODE_MAJOR" -ge 18 ]] || die "Node.js >= 18 required (found v$(node --version))"
command -v npx &>/dev/null || die "npx is required but not found."

# =========================== Portable Directory Resolution ====================

PORTABLE_DIR="${PORTABLE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
DATA_DIR="$PORTABLE_DIR/claude_env"

if ! mkdir -p "$DATA_DIR" 2>/dev/null; then
    die "Cannot create directories in '$PORTABLE_DIR'. Is the filesystem read-only?"
fi

# =========================== Status ===========================================

show_status() {
    echo "claudecode-portable.sh v${SCRIPT_VERSION}"
    echo ""
    echo "Portable directory: $PORTABLE_DIR"
    echo "Data directory:     $DATA_DIR"
    echo "Node.js version:    $(node --version)"
    echo "npx path:           $(command -v npx)"
    echo ""

    # Check npx cache for claude-code
    local npx_cache
    npx_cache="$(npm config get cache)/_npx" 2>/dev/null || true
    if [[ -d "$npx_cache" ]]; then
        local cached
        cached=$(find "$npx_cache" -maxdepth 2 -name "package.json" -exec grep -l "claude-code" {} \; 2>/dev/null || true)
        if [[ -n "$cached" ]]; then
            echo "npx cache:          @anthropic-ai/claude-code is cached"
        else
            echo "npx cache:          @anthropic-ai/claude-code not yet cached"
        fi
    else
        echo "npx cache:          (cache directory not found)"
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

# =========================== Update (clear npx cache) =========================

if $FLAG_UPDATE; then
    info "Clearing npx cache for @anthropic-ai/claude-code..."
    npx_cache="$(npm config get cache)/_npx" 2>/dev/null || true
    if [[ -d "$npx_cache" ]]; then
        find "$npx_cache" -maxdepth 2 -name "package.json" -exec grep -l "claude-code" {} \; 2>/dev/null | while read -r f; do
            rm -rf "$(dirname "$f")"
        done
        success "Cache cleared"
    else
        warn "npx cache directory not found — nothing to clear"
    fi
fi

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

NPX_ARGS=("npx" "--yes")

if [[ -n "$PIN_VERSION" ]]; then
    NPX_ARGS+=("@anthropic-ai/claude-code@${PIN_VERSION}")
else
    NPX_ARGS+=("@anthropic-ai/claude-code@stable")
fi

info "Launching Claude Code via npx..."
exec "${NPX_ARGS[@]}" ${PASSTHROUGH_ARGS[@]+"${PASSTHROUGH_ARGS[@]}"}
