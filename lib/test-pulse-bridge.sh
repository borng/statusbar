#!/bin/bash
# Validates the JSON contract from claude_status.py --json
# Run after any claude-pulse update to catch breaking changes.
#
# Usage: bash lib/test-pulse-bridge.sh
# Exit 0 = all checks pass, Exit 1 = contract broken

PULSE_SCRIPT="/workspaces/playground/tools/claude-pulse/claude_status.py"
PASS=0
FAIL=0

check() {
  local desc="$1" result="$2"
  if [ "$result" = "true" ]; then
    echo "  PASS  $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL  $desc"
    FAIL=$((FAIL + 1))
  fi
}

echo "Pulse Bridge Contract Test"
echo "=========================="

# --- Fetch JSON ---
if [ ! -f "$PULSE_SCRIPT" ]; then
  echo "FAIL: claude_status.py not found at $PULSE_SCRIPT"
  exit 1
fi

json=$(python3 "$PULSE_SCRIPT" --json 2>/dev/null)
if [ -z "$json" ]; then
  echo "FAIL: --json returned empty output"
  exit 1
fi

echo "Raw output: $json"
echo ""

# --- Check valid JSON ---
if ! echo "$json" | jq . >/dev/null 2>&1; then
  echo "FAIL: output is not valid JSON"
  exit 1
fi

# --- If error response, that's a valid contract response ---
error=$(echo "$json" | jq -r '.error // empty')
if [ -n "$error" ]; then
  echo "Got error response: $error (this is a valid contract response)"
  check "version field exists" "$(echo "$json" | jq 'has("version")' 2>/dev/null)"
  check "version equals 1" "$(echo "$json" | jq '.version == 1' 2>/dev/null)"
  echo ""
  echo "Results: $PASS passed, $FAIL failed (error response, data checks skipped)"
  [ "$FAIL" -eq 0 ] && exit 0 || exit 1
fi

# --- Version ---
check "version field exists" "$(echo "$json" | jq 'has("version")' 2>/dev/null)"
check "version equals 1" "$(echo "$json" | jq '.version == 1' 2>/dev/null)"

# --- five_hour ---
check "five_hour object exists" "$(echo "$json" | jq 'has("five_hour")' 2>/dev/null)"
check "five_hour.utilization is number" "$(echo "$json" | jq '.five_hour.utilization | type == "number"' 2>/dev/null)"
check "five_hour.utilization in 0-100" "$(echo "$json" | jq '.five_hour.utilization >= 0 and .five_hour.utilization <= 100' 2>/dev/null)"
check "five_hour.resets_at is string or null" "$(echo "$json" | jq '(.five_hour.resets_at | type) == "string" or (.five_hour.resets_at | type) == "null"' 2>/dev/null)"
check "five_hour.reset_in is string or null" "$(echo "$json" | jq '(.five_hour.reset_in | type) == "string" or (.five_hour.reset_in | type) == "null"' 2>/dev/null)"

# --- seven_day ---
check "seven_day object exists" "$(echo "$json" | jq 'has("seven_day")' 2>/dev/null)"
check "seven_day.utilization is number" "$(echo "$json" | jq '.seven_day.utilization | type == "number"' 2>/dev/null)"
check "seven_day.utilization in 0-100" "$(echo "$json" | jq '.seven_day.utilization >= 0 and .seven_day.utilization <= 100' 2>/dev/null)"
check "seven_day.resets_at is string or null" "$(echo "$json" | jq '(.seven_day.resets_at | type) == "string" or (.seven_day.resets_at | type) == "null"' 2>/dev/null)"
check "seven_day.reset_in is string or null" "$(echo "$json" | jq '(.seven_day.reset_in | type) == "string" or (.seven_day.reset_in | type) == "null"' 2>/dev/null)"

# --- velocity ---
check "velocity is number or null" "$(echo "$json" | jq '(.velocity | type) == "number" or (.velocity | type) == "null"' 2>/dev/null)"

# --- runway ---
check "runway is string or null" "$(echo "$json" | jq '(.runway | type) == "string" or (.runway | type) == "null"' 2>/dev/null)"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
