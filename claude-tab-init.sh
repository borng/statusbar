#!/bin/bash
# claude-tab-init.sh — SessionStart hook
# Stamps the terminal tab title with a stable "claude: <project>" prefix
# so focus-terminal.ahk can reliably find the correct tab via UIA.
#
# Also writes a marker file keyed by TTY so that PROMPT_COMMAND (via
# claude-tab-prompt.bash) can maintain the prefix while showing dynamic
# info like the current directory.
#
# No suppressApplicationTitle needed — PROMPT_COMMAND re-asserts the
# prefixed title on every prompt.
#
# Note: Hooks run without /dev/tty, so we find the controlling terminal
# via ps and write to it directly.
#
# Usage: Called by Claude Code SessionStart hook (settings.json)
# Pair with: source claude-tab-prompt.bash in .bashrc

set -euo pipefail

PROJDIR="${CLAUDE_PROJECT_DIR:-}"
PROJ=$(basename "${PROJDIR:-unknown}")

# Hooks don't have /dev/tty. Find the controlling terminal via ps.
# The hook subprocess itself may not have a TTY (ps shows "?"), but its
# parent (Claude Code) or grandparent (user's shell) will. Walk up the
# process tree until we find one.
TTY_NAME=""
pid=$$
for _ in 1 2 3 4 5; do
    candidate=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
    if [[ -n "$candidate" && "$candidate" != "?" ]]; then
        TTY_NAME="$candidate"
        break
    fi
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ') || break
    [[ -z "$pid" || "$pid" == "0" || "$pid" == "1" ]] && break
done

if [[ -n "$TTY_NAME" && "$TTY_NAME" != "?" ]]; then
    TTY_PATH="/dev/$TTY_NAME"

    # Set initial tab title via OSC 0
    printf '\033]0;claude: %s\033\\' "$PROJ" > "$TTY_PATH" 2>/dev/null || true

    # Write marker file keyed by TTY path so PROMPT_COMMAND can pick it up.
    # Key format matches what `tty | tr '/' '-'` produces in the shell.
    TTY_KEY=$(echo "$TTY_PATH" | tr '/' '-')
    echo "$PROJ" > "/tmp/claude-tab${TTY_KEY}"
fi

# Read and discard stdin (hook provides JSON with session_id etc.)
cat >/dev/null 2>&1 || true
