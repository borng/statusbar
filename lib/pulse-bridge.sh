#!/bin/bash
# Bridge to claude-pulse: fetches real API usage data via claude_status.py --json
# Output: JSON with five_hour, seven_day, velocity, runway (or {} on failure)
# Cached for 60s at /tmp/claude-pulse-bridge.json

PULSE_SCRIPT="/workspaces/playground/tools/claude-pulse/claude_status.py"
CACHE="/tmp/claude-pulse-bridge.json"
CACHE_TTL=60  # seconds

# --- Check cache ---
if [ -f "$CACHE" ]; then
  cache_age=$(( $(date +%s) - $(stat -c %Y "$CACHE" 2>/dev/null || echo 0) ))
  if [ "$cache_age" -lt "$CACHE_TTL" ]; then
    cat "$CACHE"
    exit 0
  fi
fi

# --- Call claude_status.py --json ---
if [ ! -f "$PULSE_SCRIPT" ]; then
  echo "{}"
  exit 0
fi

result=$(python3 "$PULSE_SCRIPT" --json 2>/dev/null)

# Validate: must be JSON with version 1
if [ -z "$result" ]; then
  echo "{}"
  exit 0
fi

version=$(echo "$result" | jq -r '.version // empty' 2>/dev/null)
if [ "$version" != "1" ]; then
  echo "{}"
  exit 0
fi

# Check for error responses — still cache them briefly to avoid hammering
error=$(echo "$result" | jq -r '.error // empty' 2>/dev/null)
if [ -n "$error" ]; then
  echo "$result" > "$CACHE"
  echo "{}"
  exit 0
fi

echo "$result" > "$CACHE"
echo "$result"
