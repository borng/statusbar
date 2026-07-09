#!/bin/bash
# Install statusbar into Claude Code settings
# Adds: statusLine command + 3 hooks (PostToolUse, PostToolUseFailure, SessionEnd)
# Safe: backs up settings before any change; auto-restores on failure

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SETTINGS="$HOME/.claude/settings.json"
BACKUP="$HOME/.claude/settings.json.bak"

# --- Paths ---
STATUSLINE="bash ${SCRIPT_DIR}/statusline.sh"
HOOK_PTU="${SCRIPT_DIR}/hooks/post-tool-use.sh"
HOOK_PTUF="${SCRIPT_DIR}/hooks/post-tool-use-failure.sh"
HOOK_SE="${SCRIPT_DIR}/hooks/session-cleanup.sh"
# Data feeds sourced by statusline.sh at render time (not hooks, but required):
BRIDGE_CSWAP="${SCRIPT_DIR}/lib/cswap-bridge.sh"   # Fable cap + other-account name
BRIDGE_PULSE="${SCRIPT_DIR}/lib/pulse-bridge.sh"   # fallback 5h/weekly if stdin lacks rate_limits

# --- Verify required scripts exist ---
for f in "$HOOK_PTU" "$HOOK_PTUF" "$HOOK_SE" "$BRIDGE_CSWAP" "$BRIDGE_PULSE" "${SCRIPT_DIR}/statusline.sh"; do
  if [ ! -f "$f" ]; then
    echo "ERROR: Missing $f"
    exit 1
  fi
done

# --- Make scripts executable (hooks run as bare paths → need +x) ---
chmod +x "${SCRIPT_DIR}/statusline.sh" "${SCRIPT_DIR}"/hooks/*.sh "${SCRIPT_DIR}"/lib/*.sh 2>/dev/null || true

# --- Ensure settings file exists ---
if [ ! -f "$SETTINGS" ]; then
  echo "{}" > "$SETTINGS"
fi

# --- Back up before any changes ---
cp "$SETTINGS" "$BACKUP"
echo "Backed up settings to $BACKUP"
echo ""

# --- Safe write helper: validates JSON, restores on failure ---
safe_write() {
  local tmp="$1"
  if jq empty "$tmp" 2>/dev/null; then
    mv "$tmp" "$SETTINGS"
  else
    echo "ERROR: jq produced invalid JSON — restoring backup"
    cp "$BACKUP" "$SETTINGS"
    rm -f "$tmp"
    exit 1
  fi
}

# --- Set statusLine command ---
existing=$(jq -r '.statusLine.command // empty' "$SETTINGS" 2>/dev/null)
if [ "$existing" = "$STATUSLINE" ]; then
  echo "  ✓ statusLine already set"
else
  tmp=$(mktemp)
  jq --arg cmd "$STATUSLINE" '.statusLine = {"type":"command","command":$cmd}' "$SETTINGS" > "$tmp"
  safe_write "$tmp"
  if [ -n "$existing" ]; then
    echo "  ~ statusLine updated (was: $existing)"
  else
    echo "  + statusLine set"
  fi
fi

# --- Helper: add a hook entry if not already present ---
add_hook() {
  local event="$1"
  local command="$2"
  local async="${3:-false}"

  # Check if this exact command is already registered under this event
  local exists
  exists=$(jq -r --arg evt "$event" --arg cmd "$command" \
    '[.hooks[$evt] // [] | .[].hooks[]? | select(.command == $cmd)] | length' \
    "$SETTINGS" 2>/dev/null || echo "0")

  if [ "$exists" != "0" ]; then
    echo "  ✓ $event hook already present"
    return
  fi

  # Build the hook entry
  local hook_obj
  if [ "$async" = "true" ]; then
    hook_obj=$(jq -n --arg cmd "$command" '{"type":"command","command":$cmd,"async":true}')
  else
    hook_obj=$(jq -n --arg cmd "$command" '{"type":"command","command":$cmd}')
  fi

  # Append to the event's hook array (create if missing)
  tmp=$(mktemp)
  jq --arg evt "$event" --argjson hook "$hook_obj" \
    '.hooks[$evt] = ((.hooks[$evt] // []) + [{"hooks":[$hook]}])' \
    "$SETTINGS" > "$tmp"
  safe_write "$tmp"

  echo "  + $event hook added"
}

echo "Installing statusbar..."
echo ""
add_hook "PostToolUse"        "$HOOK_PTU"  true
add_hook "PostToolUseFailure" "$HOOK_PTUF" false
add_hook "SessionEnd"         "$HOOK_SE"   false

echo ""
echo "Done. Restart Claude Code to activate."
