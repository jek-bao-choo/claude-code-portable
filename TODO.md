You are a System Administrator. Your task is to propose a comprehensive plan to create a truly portable Claude Code environment (one that requires no global installation, doesn't pollute the host system, and can run from a localized folder or USB drive) WITHOUT LOSING FUNCTIONALITIES, working across macOS (Apple Silicon/Intel) and Linux.

Please research and plan for the below. A portable environment must keep all files strictly within the script's directory. The portable script should act as a wrapper with the following behaviors:

1. Dynamic Architecture Detection & Fetching: The script will automatically check the current host OS (uname -s) and architecture (uname -m).
2. Binary Extraction: The official https://claude.ai/install.sh script defaults to installing in ~/.local/bin and modifying host profiles. Your plan must include a way to safely parse the installer for the direct raw binary URL or override its paths so the binary is downloaded strictly into the portable directory. It should validate if this local binary exists, download it if missing, and execute it while passing along user arguments.
3. Strict Environment & Data Wrapping: To prevent data leakage (like auth tokens and config files), the script must encapsulate environment variables. Crucially, it must temporarily override $HOME (and any relevant XDG variables) during execution so that Claude Code writes its ~/.claude directory and ~/.claude.json file directly to the portable folder, not the host machine.
4. Auto-Update Prevention: The script must export DISABLE_AUTOUPDATER=1 to prevent background updates from corrupting the portable binary if a USB drive is ejected.

To meet my requirements, I want a dual-script approach: One Bash script (claudecode-portable.sh) for UNIX-like systems (Linux/macOS) and a plan for a future PowerShell script (claudecode-portable.ps1) for native Windows environments.

The script could look like this:

```shell
#!/usr/bin/env bash
# ==============================================================================
# Script: claudecode-portable.sh
# Description: A zero-install, zero-pollution portable wrapper for Claude Code.
# OS Compatibility: macOS (Intel/Apple Silicon), Linux
# ==============================================================================

# 1. Define the exact directory where this script currently lives (e.g., the USB drive)
PORTABLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 2. Define the isolated "spoofed" home directory for Claude
DATA_DIR="$PORTABLE_DIR/claude_env"

# Create the folder structure if it doesn't exist
mkdir -p "$DATA_DIR"

# 3. STRICT ENVIRONMENT ENCAPSULATION
# We hijack the home and XDG variables. Anything executed from this script downward 
# will think $DATA_DIR is the root user directory of the machine.
export HOME="$DATA_DIR"
export XDG_CONFIG_HOME="$DATA_DIR/.config"
export XDG_DATA_HOME="$DATA_DIR/.local/share"
export XDG_STATE_HOME="$DATA_DIR/.local/state"
export XDG_CACHE_HOME="$DATA_DIR/.cache"

# 4. AUTO-UPDATE PREVENTION
# Crucial for portable drives: prevents Claude from downloading an update in the 
# background, which would corrupt the binary if you physically ejected the drive.
export DISABLE_AUTOUPDATER=1

# 5. DYNAMIC FETCHING & VALIDATION
# Because we spoofed $HOME, the official Anthropic script will drop the binary here:
CLAUDE_BIN="$DATA_DIR/.local/bin/claude"

if [ ! -f "$CLAUDE_BIN" ]; then
    echo "=> [Setup] Portable Claude Code not found in this directory."
    echo "=> [Setup] Fetching the latest binary directly from Anthropic..."
    
    # We pipe the official installer into bash. Because $HOME is hijacked, 
    # it safely isolates the installation to our portable folder.
    curl -fsSL https://claude.ai/install.sh | bash
    
    if [ ! -f "$CLAUDE_BIN" ]; then
        echo "=> [Error] Installation failed. Check your internet connection."
        exit 1
    fi
    echo "=> [Setup] Portable installation complete!"
    echo "------------------------------------------------------"
fi

# 6. EXECUTION
# The 'exec' command replaces the current wrapper shell with the Claude process,
# passing along any arguments you typed (like 'claudecode-portable.sh "fix my code"').
# The isolated environment variables remain locked in for the lifespan of this process.
exec "$CLAUDE_BIN" "$@"
```