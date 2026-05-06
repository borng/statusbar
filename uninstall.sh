#!/bin/bash
# Uninstall statusbar from Claude Code settings
# Removes: statusLine command + statusbar hook entries
# Safe: backs up settings before any change; auto-restores on failure

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SETTINGS="$HOME/.claude/settings.json"
BACKUP="$HOME/.claude/settings.json.bak"

if [ ! -f "$SETTINGS" ]; then
  echo "No settings file found at $SETTINGS — nothing to uninstall."
  exit 0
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

# --- Remove statusLine if it points to our script ---
existing=$(jq -r '.statusLine.command // empty' "$SETTINGS" 2>/dev/null)
if echo "$existing" | grep -q "$SCRIPT_DIR"; then
  tmp=$(mktemp)
  jq 'del(.statusLine)' "$SETTINGS" > "$tmp"
  safe_write "$tmp"
  echo "  - statusLine removed"
else
  echo "  ✓ statusLine not ours (unchanged)"
fi

# --- Remove hook entries matching our script paths ---
# Strategy: filter our commands out of each group's .hooks array,
# drop groups that become empty, delete the event key if no groups remain.
remove_hook() {
  local event="$1"

  # Count our commands before
  local count
  count=$(jq -r --arg evt "$event" --arg dir "$SCRIPT_DIR" \
    '[.hooks[$evt] // [] | .[].hooks[]? | select(.command | test($dir))] | length' \
    "$SETTINGS" 2>/dev/null || echo "0")

  if [ "$count" = "0" ]; then
    echo "  ✓ $event has no statusbar hooks (unchanged)"
    return
  fi

  tmp=$(mktemp)
  jq --arg evt "$event" --arg dir "$SCRIPT_DIR" '
    (.hooks[$evt] // []) as $groups |
    [ $groups[] |
      .hooks = [.hooks[] | select(.command | test($dir) | not)] |
      select(.hooks | length > 0)
    ] as $filtered |
    if ($filtered | length) == 0 then del(.hooks[$evt])
    else .hooks[$evt] = $filtered end
  ' "$SETTINGS" > "$tmp"
  safe_write "$tmp"

  echo "  - $event: removed $count statusbar hook(s)"
}

echo "Uninstalling statusbar..."
echo ""
remove_hook "PostToolUse"
remove_hook "PostToolUseFailure"
remove_hook "UserPromptSubmit"
remove_hook "SessionEnd"

echo ""
echo "Done. Restart Claude Code for changes to take effect."
echo "Backup at $BACKUP if you need to restore."
