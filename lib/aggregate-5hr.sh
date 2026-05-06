#!/bin/bash
# Aggregates 5-hour rolling window usage from /tmp/claude-5hr-log.txt
# Output: fh_used|fh_elapsed  (e.g., "42|3.2")
#
# fh_used:    percentage of estimated 5hr capacity consumed
# fh_elapsed: hours since first entry in window (how far into the 5hr window)
#
# Cached for 60s via /tmp/claude-5hr-cache.txt to avoid re-parsing on every refresh.

LOGFILE="/tmp/claude-5hr-log.txt"
CACHE="/tmp/claude-5hr-cache.txt"
CACHE_TTL=60  # seconds

# --- Check cache ---
if [ -f "$CACHE" ]; then
  cache_age=$(( $(date +%s) - $(stat -c %Y "$CACHE" 2>/dev/null || echo 0) ))
  if [ "$cache_age" -lt "$CACHE_TTL" ]; then
    cat "$CACHE"
    exit 0
  fi
fi

# --- No log = no data ---
if [ ! -f "$LOGFILE" ] || [ ! -s "$LOGFILE" ]; then
  echo ""
  exit 0
fi

now=$(date +%s)
cutoff=$((now - 18000))  # 5 hours = 18000 seconds

# Count entries in window
count=$(awk -F'|' -v c="$cutoff" '$1 >= c' "$LOGFILE" 2>/dev/null | wc -l)

# Nothing in window
if [ "$count" -eq 0 ]; then
  echo "" > "$CACHE"
  cat "$CACHE"
  exit 0
fi

# Find earliest entry in window to calculate elapsed time
earliest=$(awk -F'|' -v c="$cutoff" '$1 >= c {print $1; exit}' "$LOGFILE" 2>/dev/null)
if [ -z "$earliest" ]; then
  echo "" > "$CACHE"
  cat "$CACHE"
  exit 0
fi

# Elapsed hours (time since first entry in window)
elapsed_secs=$((now - earliest))
elapsed_hrs=$(echo "scale=1; $elapsed_secs / 3600" | bc 2>/dev/null || echo "0")
# Minimum 0.1 to avoid division by zero downstream
[ "$elapsed_hrs" = "0" ] && elapsed_hrs="0.1"

# Capacity estimate: ~1500 tool calls per 5hr window (conservative)
# Derived from: peak day had 3,234 tool calls across ~10 active hours
# So ~1,600 tool calls per 5hrs at peak, ~800 at average.
# Using 1500 as a reasonable "you should worry" threshold.
capacity=1500

# Percentage used
used=$(( count * 100 / capacity ))
[ "$used" -gt 100 ] && used=100

echo "${used}|${elapsed_hrs}" > "$CACHE"
cat "$CACHE"
