#!/bin/bash
# Aggregates weekly usage from ~/.claude/stats-cache.json
# Output: wk_used|wk_reset_hrs  (e.g., "94|16")
#
# wk_used:      percentage of weekly budget consumed
# wk_reset_hrs: hours until next midnight UTC (when the oldest day's
#               messages fully exit the rolling 7-day window)
#
# Cached for 300s (5min) — stats-cache updates ~daily.

STATS="$HOME/.claude/stats-cache.json"
CACHE="/tmp/claude-weekly-cache.txt"
CACHE_TTL=300  # seconds

# --- Check cache ---
if [ -f "$CACHE" ]; then
  cache_age=$(( $(date +%s) - $(stat -c %Y "$CACHE" 2>/dev/null || echo 0) ))
  if [ "$cache_age" -lt "$CACHE_TTL" ]; then
    cat "$CACHE"
    exit 0
  fi
fi

# --- No stats file = no data ---
if [ ! -f "$STATS" ]; then
  echo ""
  exit 0
fi

# Weekly budget: calibrated from Anthropic quota feedback.
#   2026-02-17: 75,127 msgs at reported ~94% → budget ≈ 80k
#   Previous calibration (101k) was too high — Opus-heavy usage
#   consumes far more tokens per message than Sonnet.
#   Rate limits are token-based; message count is a rough proxy.
#   Re-tune when model usage patterns shift.
weekly_budget=80000

# Sum last 7 days of message counts
today=$(date -u +%Y-%m-%d)
week_ago=$(date -u -d '7 days ago' +%Y-%m-%d 2>/dev/null || date -u -v-7d +%Y-%m-%d 2>/dev/null)

week_msgs=$(jq --arg start "$week_ago" \
  '[.dailyActivity[] | select(.date >= $start) | .messageCount] | add // 0' \
  "$STATS" 2>/dev/null || echo "0")

# Percentage used
if [ "$weekly_budget" -gt 0 ] && [ "$week_msgs" -gt 0 ]; then
  used=$(( week_msgs * 100 / weekly_budget ))
  [ "$used" -gt 100 ] && used=100
else
  used=0
fi

# --- Hours until next midnight UTC ---
# The rolling window shifts continuously, but stats track daily granularity.
# At each midnight UTC, the oldest full day's messages exit the window.
# This countdown tells you when the next batch of old messages drops off.
now_epoch=$(date +%s)
tomorrow_midnight=$(date -u -d 'tomorrow 00:00:00' +%s 2>/dev/null || \
                    date -u -v+1d -j -f '%Y-%m-%d %H:%M:%S' "$(date -u +%Y-%m-%d) 00:00:00" +%s 2>/dev/null)

if [ -n "$tomorrow_midnight" ]; then
  reset_hrs=$(( (tomorrow_midnight - now_epoch) / 3600 ))
  [ "$reset_hrs" -lt 0 ] && reset_hrs=0
else
  reset_hrs=0
fi

echo "${used}|${reset_hrs}" > "$CACHE"
cat "$CACHE"
