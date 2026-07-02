#!/usr/bin/env bash
# Rate-limit sentinel wrapper for the usage-governor.
#
# Claude Code pipes a JSON blob (incl. .rate_limits) to the statusLine command
# on every render. The ONLY place that JSON is exposed is the status line — so
# we capture the 5h/7d rate-limit windows to a sentinel file here, then delegate
# rendering to the existing pulse status bar so its output is unchanged.
#
# Sentinel format (single line, pipe-delimited):
#   <five_hour_pct>|<five_hour_resets_at>|<seven_day_pct>|<seven_day_resets_at>|<written_epoch>
# Consumed by the main-loop batch governor between batches — see USAGE_GOVERNOR.md.

input=$(cat)

# --- record rate limits for the governor (best-effort, never fatal) ---
{
  five=$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)
  if [ -n "$five" ]; then
    fr=$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.resets_at // empty' 2>/dev/null)
    wk=$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty' 2>/dev/null)
    wr=$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.resets_at // empty' 2>/dev/null)
    printf '%s|%s|%s|%s|%s\n' "$five" "$fr" "$wk" "$wr" "$(date +%s)" \
      > /tmp/claude-rate-limits.txt 2>/dev/null
  fi
} 2>/dev/null

# --- delegate to the existing pulse status bar (output unchanged) ---
ORIG="/workspaces/playground/tools/statusbar/statusline.sh"
if [ -x "$ORIG" ] || [ -f "$ORIG" ]; then
  printf '%s' "$input" | bash "$ORIG"
else
  # Fallback: minimal render if the pulse bar is missing.
  model=$(printf '%s' "$input" | jq -r '.model.display_name // "Claude"' 2>/dev/null)
  if [ -n "${five:-}" ]; then
    printf '[%s] 5h %.0f%%' "$model" "$five"
  else
    printf '[%s]' "$model"
  fi
fi
