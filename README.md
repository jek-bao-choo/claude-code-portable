# claudecode-portable.sh

Zero-install, zero-pollution portable wrapper for Claude Code. Downloads and runs Claude Code entirely from a local folder — nothing touches your host system.

## Quick Start

```bash
chmod +x claudecode-portable.sh
ANTHROPIC_API_KEY=sk-ant-... ./claudecode-portable.sh
```

## Passing Credentials

Three variables are relevant for authentication:

| Variable | Purpose |
|---|---|
| `ANTHROPIC_API_KEY` | API key for direct Anthropic access |
| `ANTHROPIC_AUTH_TOKEN` | OAuth/session token (e.g. from `claude.ai`) |
| `ANTHROPIC_BASE_URL` | Custom API endpoint (proxies, enterprise gateways) |

### Method 1: Inline prefix (recommended)

Variables are scoped to the child process only — nothing is exported into your shell:

```bash
ANTHROPIC_API_KEY=sk-ant-xxx ./claudecode-portable.sh
```

```bash
ANTHROPIC_BASE_URL=https://proxy.corp.internal ANTHROPIC_AUTH_TOKEN=tok-xxx ./claudecode-portable.sh
```

### Method 2: `env` command

Equivalent to inline prefix, just more explicit:

```bash
env ANTHROPIC_API_KEY=sk-ant-xxx ./claudecode-portable.sh
```

### Tip: Keep keys out of shell history

```bash
read -rs ANTHROPIC_API_KEY && ANTHROPIC_API_KEY="$ANTHROPIC_API_KEY" ./claudecode-portable.sh
```

## Script Options

| Flag | Description |
|---|---|
| `--help`, `-h` | Show help message |
| `--status` | Show installed version, paths, and environment info |
| `--update` | Force re-download of the Claude Code binary |
| `--version VER` | Pin and download a specific version |

Arguments after `--` are passed through to Claude Code:

```bash
./claudecode-portable.sh -- --help
```

## Directory Layout

```
claudecode-portable/
├── claudecode-portable.sh    # The wrapper script
├── bin/
│   ├── claude-<ver>-<platform>   # Downloaded binary
│   ├── claude-current            # Symlink → active binary
│   └── .current-version         # Installed version marker
└── claude_env/               # Sandboxed HOME directory
    ├── .claude/              # Claude Code config
    ├── .config/
    ├── .local/
    ├── .cache/
    ├── .ssh → ~/.ssh         # Symlinked from host
    └── .gnupg → ~/.gnupg    # Symlinked from host
```

All data stays inside this directory. Set `PORTABLE_DIR` to override the location.
