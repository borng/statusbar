#!/bin/bash
# Hook: SessionEnd — fires when a session terminates
# Duties:
#   1. Flush session summary to persistent trend log
#   2. Clean up /tmp session files
#
# Input: JSON on stdin with session_id, reason, etc.
# Must exit 0

input=$(cat)
session_id=$(echo "$input" | jq -r '.session_id // empty' 2>/dev/null)
reason=$(echo "$input" | jq -r '.reason // empty' 2>/dev/null)

[ -z "$session_id" ] && exit 0

# --- 1. Flush trend summary to persistent log ---
trend_log="$HOME/.claude/usage-trends.jsonl"

# Collect session metrics
err_file="/tmp/claude-errors-${session_id}.txt"
goal_file="/tmp/claude-goal-${session_id}.txt"

errors=$(cat "$err_file" 2>/dev/null || echo "0")
goal=$(cat "$goal_file" 2>/dev/null || echo "")

# Count this session's tool uses from the 5hr log
tool_uses=0
if [ -f /tmp/claude-5hr-log.txt ]; then
  tool_uses=$(grep -c "|${session_id}|" /tmp/claude-5hr-log.txt 2>/dev/null || echo "0")
fi

# Calculate 5hr window usage at session end (snapshot for trend)
now=$(date +%s)
cutoff=$((now - 18000))  # 5 hours ago
fh_total=0
if [ -f /tmp/claude-5hr-log.txt ]; then
  fh_total=$(awk -F'|' -v c="$cutoff" '$1 >= c' /tmp/claude-5hr-log.txt 2>/dev/null | wc -l)
fi

# Write trend line (JSONL — one JSON object per line)
jq -n \
  --arg sid "$session_id" \
  --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg reason "$reason" \
  --argjson errors "$errors" \
  --arg goal "$goal" \
  --argjson tool_uses "$tool_uses" \
  --argjson fh_window_total "$fh_total" \
  '{
    session_id: $sid,
    ended_at: $ts,
    reason: $reason,
    errors: $errors,
    goal: $goal,
    tool_uses: $tool_uses,
    fh_window_snapshot: $fh_window_total
  }' >> "$trend_log"

# --- 2. Clean up /tmp session files ---
rm -f "$err_file" "$goal_file"

# Don't clean 5hr log — it's shared across sessions and time-windowed.
# Old entries are naturally ignored by the 5hr cutoff in aggregate-5hr.sh.
# Prune entries older than 6 hours to prevent unbounded growth.
if [ -f /tmp/claude-5hr-log.txt ]; then
  prune_cutoff=$((now - 21600))  # 6 hours
  tmp_file=$(mktemp)
  awk -F'|' -v c="$prune_cutoff" '$1 >= c' /tmp/claude-5hr-log.txt > "$tmp_file" 2>/dev/null
  mv "$tmp_file" /tmp/claude-5hr-log.txt
fi

exit 0
