#!/bin/bash
# Hook: PostToolUseFailure — fires after every failed tool call
# Duties:
#   1. Append timestamp to 5hr rolling log (failures count toward rate limit too)
#   2. Increment per-session error counter
#   3. Flip session goal to 🔍 debug (something broke, we're now debugging)
#
# Input: JSON on stdin with session_id, tool_name, error, etc.
# Must exit 0

input=$(cat)
session_id=$(echo "$input" | jq -r '.session_id // empty' 2>/dev/null)
tool_name=$(echo "$input" | jq -r '.tool_name // empty' 2>/dev/null)

# 1. 5hr log (failures are API calls too)
echo "$(date +%s)|${session_id:-unknown}|${tool_name:-unknown}" >> /tmp/claude-5hr-log.txt

# 2. Error counter per session
if [ -n "$session_id" ]; then
  err_file="/tmp/claude-errors-${session_id}.txt"
  if [ -f "$err_file" ]; then
    count=$(cat "$err_file" 2>/dev/null || echo "0")
    echo $(( count + 1 )) > "$err_file"
  else
    echo 1 > "$err_file"
  fi

  # 3. Flip goal to debug — strongest signal, something failed
  echo "🔍" > "/tmp/claude-goal-${session_id}.txt"
fi

exit 0
