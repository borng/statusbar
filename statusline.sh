#!/bin/bash
# Claude Code custom status line v6 — real API data via claude-pulse bridge
# Repo: /workspaces/playground/status bar/
#
# Layout (D+B hybrid — traffic light cluster with progressive disclosure):
#
#   Single-row (default):
#     [dots] [bar] [used]% [details...] │ [dir] ⎇ [branch] │ [goal] │ [model] [effort] │ [$cost]
#
#   Two-row (when this session IS an agent — .agent present):
#     Row 1: [agent-name] │ [goal] │ [model] [effort] │ [$cost]
#     Row 2: [dots] [bar] [used]% [details...] │ [dir] ⎇ [branch]
#
#   ANSI colors: green/yellow/red bar, cyan agent badge, dim separators,
#   colored cost ($dim <$1, $yellow $1-5, $red >$5)
#
# The statusLine JSON input provides:
#   .workspace.current_dir
#   .model.display_name
#   .context_window.remaining_percentage
#
# Effort level (from ~/.claude/settings.json .effortLevel):
#   Shown as dimmed [H]igh or [L]ow next to model name.
#   Hidden when "medium" (default). Not available in statusLine JSON.
#
# =======================================================================
# THRESHOLD CALIBRATION (from 2,589 sessions / 22,141 messages)
# =======================================================================
#
# Context window (4-tier with 🟠 at the cliff):
#   55.0% of sessions end "partially achieved"
#   Only 8.9% of sessions "fully achieved"
#   → 🔵 <25%  🟢 25-39%  🟡 40-54%  🟠 55-64%  🔴 65%+
#
# 5-hour window (absolute):
#   Hard rate limit — hitting it blocks you entirely
#   User runs 1,581 msgs/day in concentrated bursts
#   Morning peak (hr 8-9 UTC) = 29% of all daily messages in 2 hours
#   → 🔵 <25%  🟢 25-44%  🟡 45-59%  🟠 60-69%  🔴 70%+  (shifted up 5% vs context —
#     you WANT to use quota, just not hit the wall)
#
# 5-hour window (run-rate projected):
#   → Projects <80% at reset = 🟢
#   → Projects 80-95% = 🟡
#   → Projects >95% = 🔴  (near-certain to hit hard limit)
#
# Weekly quota (absolute):
#   Longer runway, more forgiving
#   → 🟢 <50%  🟡 50-74%  🔴 75%+
#
# Weekly quota (run-rate projected):
#   → Projects <80% at reset = 🟢
#   → Projects 80-95% = 🟡
#   → Projects >95% = 🔴
#
# Error rate:
#   Avg errors/session = 3.0 (7,767 total / 2,589 sessions)
#   Bash failure rate = 13.5% (4,468 / 33,076)
#   Bad sessions (like 6305d1e0) had 6+ friction events
#   → Show 💥 only at 10+ errors (~3x average = meaningfully bad)
#
# Time-of-day usage weights (hourly message data):
#   Hour 8-9 UTC:  3,245 avg msgs/hr → peak, weight 1.00
#   Hour 4-5 UTC:  1,584 avg msgs/hr → pre-dawn burst, weight 0.49
#   Hour 18-19:    1,329 avg msgs/hr → evening prime, weight 0.41
#   Hour 21-23:    1,480 avg msgs/hr → late evening, weight 0.46
#   Hour 14-15:       13 avg msgs/hr → afternoon dead zone, weight 0.004
#
#   Simplified to 6 time blocks for bash:
#     Peak morning  (8-9 UTC):   weight 100  (baseline)
#     Early morning (4-7 UTC):   weight 49
#     Late morning  (6-7,10-11): weight 18
#     Afternoon     (12-17 UTC): weight 4
#     Evening prime (18-19, 21-23 UTC): weight 44
#     Evening dip   (20 UTC):    weight 6
#
#   Collapsed to 4 practical blocks:
#     Morning  (6-12 UTC):  weight 100  (1,469 msgs/hr avg)
#     Evening (18-24 UTC):  weight 83   (1,221 msgs/hr avg)
#     Night    (0-6 UTC):   weight 59   (  863 msgs/hr avg)
#     Afternoon(12-18 UTC): weight 9    (  137 msgs/hr avg)
#
# Parallel sessions:
#   79 overlap events across 49 sessions (1.9% of all sessions)
#   Process counting removed — Happy platform keeps processes alive (see BUGS.md)
# =======================================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# --- ANSI color palette ---
C_RESET='\033[0m'
C_DIM='\033[2m'
C_CYAN='\033[36m'
C_GREEN='\033[32m'
C_YELLOW='\033[33m'
C_RED='\033[31m'
C_MAGENTA='\033[35m'
SEP="${C_DIM}│${C_RESET}"  # dim separator used everywhere

# Right-justify safety margin (columns kept clear of the right edge). Covers
# wcwidth undercounting of emoji glyphs + any display inset so the line never
# reaches $COLUMNS and wraps. Bump this if the far-right name ever wraps.
RJUST_MARGIN=5

# Extra columns to keep clear at the far right for Claude Code's remote-control
# footer pill (the "/rc active" indicator, right-aligned on this row). Without
# this the right cluster lands in the pill's spot and CC bumps /rc to its own
# row. Only reserved when the session is bridged to claude.ai — detected via
# CLAUDE_CODE_BRIDGE_SESSION_ID (undocumented but present in the render env when
# /rc is available). Override: STATUSBAR_RC_RESERVE=N columns (0 disables).
if [ -n "${STATUSBAR_RC_RESERVE:-}" ]; then
  rc_reserve="$STATUSBAR_RC_RESERVE"
elif [ -n "${CLAUDE_CODE_BRIDGE_SESSION_ID:-}" ]; then
  rc_reserve=5
else
  rc_reserve=0
fi

# --- Countdown formatter: unix reset timestamp → "Xm" / "Xh Ym" / "1d Yh" / "Xd" ---
fmt_countdown() {  # $1 = resets_at (unix seconds), $2 = now (unix seconds)
  local diff=$(( ${1:-0} - ${2:-0} ))
  [ "$diff" -lt 0 ] && diff=0
  local d=$(( diff / 86400 )) h=$(( (diff % 86400) / 3600 )) m=$(( (diff % 3600) / 60 ))
  if [ "$d" -gt 1 ]; then
    [ "$h" -gt 0 ] && echo "${d}d ${h}h" || echo "${d}d"
  elif [ "$d" -eq 1 ]; then
    echo "1d ${h}h"
  elif [ "$h" -gt 0 ]; then
    echo "${h}h ${m}m"
  else
    echo "${m}m"
  fi
}

# --- Display width of a string, ignoring ANSI escapes (emoji count as 2 cells) ---
# Force a UTF-8 locale so wc -L measures display columns, not bytes, regardless
# of the render env's ambient locale.
vwidth() {  # $1 = string that may contain \033 escape sequences
  printf '%b' "$1" | sed $'s/\x1b\\[[0-9;]*m//g' | LC_ALL=C.UTF-8 wc -L
}

# --- Dot color by percentage (shared so the current-session and other-account
# clusters use the exact same calibrated thresholds). Empty pct → ⚪.
# dot <pct> <t_blue> <t_green> <t_yellow> <t_orange>; the ramp lives in one place. ---
dot()      { case "${1:-}" in ''|null) echo '⚪';; *) [ "$1" -ge 100 ] && echo '⚫' || { [ "$1" -lt "$2" ] && echo '🔵' || { [ "$1" -lt "$3" ] && echo '🟢' || { [ "$1" -lt "$4" ] && echo '🟡' || { [ "$1" -lt "$5" ] && echo '🟠' || echo '🔴'; }; }; }; };; esac; }
dot_5h()   { dot "${1:-}" 25 45 60 70; }
dot_week() { dot "${1:-}" 25 50 65 75; }

# --- Token count → "842" / "89k" / "1.2M" ---
fmt_tokens() {  # $1 = token count (may be empty)
  local t="${1:-}"
  [[ "$t" =~ ^[0-9]+$ ]] && [ "$t" -gt 0 ] || return 0   # no label for missing/zero
  if   [ "$t" -ge 999500 ]; then t=$(( (t + 50000) / 100000 )); printf '%d.%dM' $((t / 10)) $((t % 10))   # rounded; no "1000k"
  elif [ "$t" -ge 1000 ];    then printf '%dk' $(( (t + 500) / 1000 ))
  else printf '%d' "$t"; fi
}

# --- Context bar, 10 cells, with the token count overlaid ---
# Colors are true-color RGB matching the context dot's emoji (🔵🟢🟡🟠🔴⚫), so the
# bar is the dot's exact color on any terminal theme (the ANSI 16-color
# palette is theme-defined: "yellow" rendered khaki on some themes).
# The label starts in the first cell. Label chars inside the fill sit on a
# background block of the bar color (dark text on light fills, light text on
# dark ones); label chars past the fill are in the bar color. Other filled
# cells are █, empty cells ░, both in the bar color.
ctx_overlay_bar() {  # $1 = filled cells (0-10), $2 = "R;G;B" bar color, $3 = text "R;G;B" on the fill, $4 = label
  local f="$1" fg="\033[38;2;$2m" bg="\033[48;2;$2m" on="\033[38;2;$3m" lab="$4" out='' i c
  for ((i = 0; i < 10; i++)); do
    c=''; [ "$i" -lt "${#lab}" ] && c="${lab:i:1}"
    if [ -n "$c" ] && [ "$i" -lt "$f" ]; then
      out+="${bg}${on}${c}${C_RESET}"   # label on the fill
    elif [ -n "$c" ]; then
      out+="${fg}${c}${C_RESET}"        # label past the fill
    elif [ "$i" -lt "$f" ]; then
      out+="${fg}█${C_RESET}"           # fill
    else
      out+="${fg}░${C_RESET}"           # empty
    fi
  done
  printf '%s' "$out"
}

input=$(cat)
cwd=$(echo "$input" | jq -r '.workspace.current_dir')
model=$(echo "$input" | jq -r '.model.display_name // "?"')
rem=$(echo "$input" | jq -r '.context_window.remaining_percentage // empty | floor')
# Tokens in context now = the last turn's input + cache writes + cache reads
# (current_usage). total_input_tokens is documented as a session total, so it is
# only a fallback. Empty when neither is present → the bar shows no label.
# Second field records the source, because only current_usage is safe for
# deriving the compact window (a session total would inflate it).
IFS=$'\x1f' read -r ctx_tokens ctx_tokens_src < <(echo "$input" | jq -r '.context_window // {} |
  if (.current_usage | type) == "object" then [(.current_usage | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0) | floor), "current"]
  elif (.total_input_tokens | type) == "number" then [(.total_input_tokens | floor), "total"]
  else ["", ""] end | map(tostring) | join("\u001f")')
session_id=$(echo "$input" | jq -r '.session_id // empty')
agent=$(echo "$input" | jq -r 'if .agent then .agent else empty end')
agent_name=$(echo "$input" | jq -r 'if (.agent | type) == "object" then .agent.name // empty else empty end')
cost_usd=$(echo "$input" | jq -r '.cost.total_cost_usd // empty')

dir=$(basename "$cwd")
now_ts=$(date +%s)

# --- Git info (branch is fast; dirty status cached at 5s TTL) ---
cd "$cwd" 2>/dev/null || cd ~
if git rev-parse --git-dir >/dev/null 2>&1; then
  b=$(git -c core.useBuiltinFSMonitor=false symbolic-ref --short HEAD 2>/dev/null \
    || git rev-parse --short HEAD 2>/dev/null)

  # Cache dirty markers — diff and ls-files are expensive in large repos
  git_cache="/tmp/statusline-git-dirty-$(echo "$cwd" | md5sum 2>/dev/null | cut -c1-8)"
  git_cache_ttl=5
  cache_age=$((now_ts - $(stat -c %Y "$git_cache" 2>/dev/null || echo 0)))

  if [ "$cache_age" -gt "$git_cache_ttl" ] || [ ! -f "$git_cache" ]; then
    shortstat=$(git -c core.useBuiltinFSMonitor=false diff HEAD --shortstat 2>/dev/null)
    ins=$(echo "$shortstat" | grep -oE '[0-9]+ insertion' | grep -oE '[0-9]+')
    dels=$(echo "$shortstat" | grep -oE '[0-9]+ deletion' | grep -oE '[0-9]+')
    untracked=''
    [ -n "$(git -c core.useBuiltinFSMonitor=false ls-files --others --exclude-standard 2>/dev/null)" ] && untracked='+'
    printf '%s\t%s\t%s\n' "${ins:-0}" "${dels:-0}" "$untracked" > "$git_cache"
  fi
  IFS=$'\t' read -r ins dels untracked < "$git_cache"

  # Linked worktree? git-dir differs from the shared common-dir. Show 🌲 + name,
  # but only when the worktree name differs from the dir already shown ("$dir").
  wt=''
  if [ "$(git rev-parse --git-common-dir 2>/dev/null)" != "$(git rev-parse --git-dir 2>/dev/null)" ]; then
    wt_name=$(basename "$(git rev-parse --show-toplevel 2>/dev/null)")
    [ -n "$wt_name" ] && [ "$wt_name" != "$dir" ] && wt=" ${C_YELLOW}🌲 ${wt_name}${C_RESET}"
  fi

  gp="${wt} ⎇ ${b}${untracked}"
  [ "${ins:-0}" -gt 0 ] && gp="${gp} ${C_DIM}${C_GREEN}+${ins}${C_RESET}"
  [ "${dels:-0}" -gt 0 ] && gp="${gp} ${C_DIM}${C_RED}-${dels}${C_RESET}"
else
  gp=''
fi

# --- Usage source #1: rate_limits piped in via statusLine stdin (CC v2.1.80+) ---
# Real 5h/weekly utilization straight from Claude Code — no subprocess, no network.
# One jq → fields joined by \x1f (a non-whitespace IFS char, so an empty field
# keeps its slot; tab is IFS-whitespace and would collapse empties, shifting
# weekly into the 5h slots when five_hour is absent, e.g. on Ultra).
IFS=$'\x1f' read -r rl_fh_pct rl_fh_reset rl_wk_pct rl_wk_reset < <(echo "$input" | jq -r '
  def p(x): x // "" | if type=="number" then floor else "" end;
  [ p(.rate_limits.five_hour.used_percentage), (.rate_limits.five_hour.resets_at // ""),
    p(.rate_limits.seven_day.used_percentage), (.rate_limits.seven_day.resets_at // "") ] | map(tostring) | join("\u001f")')

# --- Usage source #2 (fallback): claude-pulse bridge, if stdin carries no rate_limits ---
if [ -z "$rl_fh_pct" ] && [ -z "$rl_wk_pct" ]; then
  pulse_json=$("$SCRIPT_DIR/lib/pulse-bridge.sh" 2>/dev/null)
  if [ -n "$pulse_json" ] && [ "$pulse_json" != "{}" ]; then
    pulse_fh_used=$(echo "$pulse_json" | jq -r '.five_hour.utilization // empty | floor')
    pulse_fh_reset=$(echo "$pulse_json" | jq -r '.five_hour.reset_in // empty')
    pulse_wk_used=$(echo "$pulse_json" | jq -r '.seven_day.utilization // empty | floor')
    pulse_wk_reset=$(echo "$pulse_json" | jq -r '.seven_day.reset_in // empty')
    pulse_velocity=$(echo "$pulse_json" | jq -r '.velocity // empty')
    pulse_runway=$(echo "$pulse_json" | jq -r '.runway // empty')
  fi
fi

# --- Fable + other-account data from cswap (cached; refreshes on swap / 10min) ---
# fable_* = the current session's (active account) Fable cap.
# other_* = the non-active account's own 5h / weekly / Fable numbers + name.
cswap_json=$("$SCRIPT_DIR/lib/cswap-bridge.sh" 2>/dev/null)
if [ -n "$cswap_json" ] && [ "$cswap_json" != "{}" ]; then
  IFS=$'\x1f' read -r active_fh_pct fable_pct fable_cd other_name other_fh_pct other_wk_pct other_fable_pct < <(
    echo "$cswap_json" | jq -r '[.activeFhPct,.fablePct,.fableCountdown,.otherName,.otherFhPct,.otherWkPct,.otherFablePct] | map(. // "" | tostring) | join("\u001f")')
fi

# --- Context usage ---
# CC's used % (100 - remaining) already counts everything in context: system
# prompt, tools, memory files, skills, messages. A fresh session starts at
# ~10%, not 0. Auto-compact fires when only a fixed ~33k-token buffer is left
# (/context: "Autocompact buffer: 33k"). Scale so 100% = that point.
# The buffer's share depends on the window CC measures against. That window is
# NOT context_window_size: Opus 5.5 reports 1M, but CC uses 400k. So derive it
# from tokens ÷ used% once used% ≥ 10 (below that, integer rounding makes the
# estimate too noisy) and fall back to the 400k share.
AUTOCOMPACT_BUFFER_TOKENS=33000
autocompact_buffer=9   # % for a 400k window (33k = 8.25%, rounded up = safe side)
if [ -n "$rem" ] && [ "$ctx_tokens_src" = current ] && [[ "${ctx_tokens:-}" =~ ^[0-9]+$ ]] \
   && [ "$ctx_tokens" -gt 0 ] && [ $((100 - rem)) -ge 10 ]; then
  ctx_window=$(( ctx_tokens * 100 / (100 - rem) ))
  autocompact_buffer=$(( (AUTOCOMPACT_BUFFER_TOKENS * 100 + ctx_window - 1) / ctx_window ))  # ceil
  [ "$autocompact_buffer" -lt 5 ] && autocompact_buffer=5
  [ "$autocompact_buffer" -gt 20 ] && autocompact_buffer=20
fi
if [ -n "$rem" ]; then
  # Scale usage so 100% = auto-compact point, not absolute zero
  effective_total=$((100 - autocompact_buffer))
  u=$(( (100 - rem) * 100 / effective_total ))
  [ "$u" -gt 100 ] && u=100
  f=$((u / 10))
  [ "$f" -gt 10 ] && f=10

  # 5-tier rainbow: 🔵→🟢→🟡→🟠→🔴 (cool-to-hot); ⚫ at 100%. The bar takes the
  # dot's exact color (Twemoji RGB); txt = label color on the fill.
  TXT_DARK='30;30;30'; TXT_LIGHT='245;245;245'
  if [ "$u" -ge 100 ]; then
    ctx_dot='⚫'; bar_rgb='90;96;102';   txt=$TXT_LIGHT
  elif [ "$u" -lt 25 ]; then
    ctx_dot='🔵'; bar_rgb='85;172;238';  txt=$TXT_DARK
  elif [ "$u" -lt 40 ]; then
    ctx_dot='🟢'; bar_rgb='120;177;89';  txt=$TXT_DARK
  elif [ "$u" -lt 55 ]; then
    ctx_dot='🟡'; bar_rgb='253;203;88';  txt=$TXT_DARK
  elif [ "$u" -lt 65 ]; then
    ctx_dot='🟠'; bar_rgb='244;144;12';  txt=$TXT_DARK
  else
    ctx_dot='🔴'; bar_rgb='221;46;68';   txt=$TXT_LIGHT
  fi

  ctx_bar="$(ctx_overlay_bar "$f" "$bar_rgb" "$txt" "$(fmt_tokens "$ctx_tokens")") ${u}%"
else
  ctx_dot='⚪'
  ctx_bar='n/a'
fi

# =====================================================================
# 5-hour window usage (stdin rate_limits, else claude-pulse bridge)
# =====================================================================
if [ -n "$rl_fh_pct" ]; then
  fh_used="$rl_fh_pct"
  fh_reset=$(fmt_countdown "$rl_fh_reset" "$now_ts")
else
  fh_used="$pulse_fh_used"
  fh_reset="${pulse_fh_reset:-?}"
fi

if [ -n "$fh_used" ]; then
  # Velocity flag: ↗ when burning > 2%/min
  rate_flag=""
  if [ -n "$pulse_velocity" ] && [ "$pulse_velocity" != "null" ]; then
    vel_high=$(echo "$pulse_velocity > 2.0" | bc -l 2>/dev/null || echo "0")
    [ "$vel_high" = "1" ] && rate_flag=' ↗'
  fi

  # 5-tier rainbow: 🔵→🟢→🟡→🟠→🔴 (cool-to-hot)
  fh_dot=$(dot_5h "$fh_used")

  # Runway display when usage is meaningful (≥45%) and runway is available
  runway_part=""
  if [ -n "$pulse_runway" ] && [ "$pulse_runway" != "null" ] && [ "$fh_used" -ge 45 ]; then
    runway_part=" ${pulse_runway}"
  fi

  # Always show countdown; add percentage + velocity + runway when yellow+
  if [ "$fh_dot" != '🟢' ] && [ "$fh_dot" != '🔵' ]; then
    fh_detail=" ${SEP} ⏱ ${fh_used}%${rate_flag}${runway_part} ⟳${fh_reset}"
  else
    fh_detail=" ${SEP} ⏱⟳${fh_reset}"
  fi
elif [ -n "$rl_wk_pct" ] && [ "$active_fh_pct" = none ]; then
  # No 5h window on this plan (e.g. Ultra) → hollow ◯, not ⚪ ("no data").
  # Needs both stdin (weekly but no five_hour) and cswap (account usage has
  # weekly but no fiveHour) to agree: stdin alone can drop a window transiently.
  fh_dot='◯'
  fh_detail=""
else
  fh_dot='⚪'
  fh_detail=""
fi

# =====================================================================
# Weekly quota usage (stdin rate_limits, else claude-pulse bridge)
# =====================================================================
# Normalize the reset to a final display string here, at the source seam, so the
# render block below never needs to know which source it came from.
if [ -n "$rl_wk_pct" ]; then
  wk_used="$rl_wk_pct"
  wk_reset=$(fmt_countdown "$rl_wk_reset" "$now_ts")
else
  wk_used="$pulse_wk_used"
  # Legacy pulse hands back a pre-formatted "56h 43m" string; simplify at scale
  # (> 48h → "2d", > 24h → "1d8h", else as-is). fmt_countdown output already is.
  wk_reset="${pulse_wk_reset:-?}"
  wk_hours=$(expr "$wk_reset" : '\([0-9]*\)h' || echo "0"); wk_hours=${wk_hours:-0}
  if [ "$wk_hours" -gt 48 ]; then
    wk_reset="$((wk_hours / 24))d"
  elif [ "$wk_hours" -gt 24 ]; then
    wk_reset="$((wk_hours / 24))d $((wk_hours % 24))h"
  fi
fi

if [ -n "$wk_used" ]; then
  # 5-tier rainbow: 🔵→🟢→🟡→🟠→🔴 (absolute thresholds for rolling window)
  wk_dot=$(dot_week "$wk_used")

  # Always show countdown; add percentage detail when yellow+
  if [ "$wk_dot" != '🟢' ] && [ "$wk_dot" != '🔵' ]; then
    wk_detail=" ${SEP} 📅 ${wk_used}% ⟳${wk_reset}"
  else
    wk_detail=" ${SEP} 📅⟳${wk_reset}"
  fi
else
  wk_dot='⚪'
  wk_detail=""
fi

# =====================================================================
# Fable weekly cap (4th circle) — per-model scoped limit from cswap.
# stdin carries no per-model data, so this always comes from the bridge.
# Shown ONLY when a Fable percentage is actually returned.
# =====================================================================
fable_dot=''
fable_detail=''
if [ -n "$fable_pct" ]; then
  # Weekly-style thresholds (Fable cap is a weekly-scoped window)
  fable_dot=$(dot_week "$fable_pct")
  # Detail (📖 = Fable) only when elevated, matching the weekly segment
  if [ "$fable_dot" != '🟢' ] && [ "$fable_dot" != '🔵' ]; then
    fable_detail=" ${SEP} 📖 ${fable_pct}% ⟳${fable_cd:-?}"
  fi
fi

# =====================================================================
# Error rate indicator (from PostToolUseFailure hook → /tmp counter)
# Only surfaces when meaningfully above normal (~3x session average)
# =====================================================================
if [ -n "$session_id" ] && [ -f "/tmp/claude-errors-${session_id}.txt" ]; then
  err_count=$(cat "/tmp/claude-errors-${session_id}.txt" 2>/dev/null)
else
  err_count=""
fi
err_threshold=10  # avg 3/session; 10 = ~3x = cascading failure territory

if [ -n "$err_count" ] && [ "$err_count" -gt "$err_threshold" ]; then
  err_part=" ${SEP} ${C_RED}💥${err_count}${C_RESET}"
else
  err_part=""
fi

# =====================================================================
# Session goal tracker (dynamic — updated by all hooks)
# Prompt: 🚀deploy 🧪test 🔍debug 🔬research ⚡perf 🔧refactor 🏗️build
# Tools:  👀read 📂find 🔎search ✏️edit 🌐web 🔄git 📦deps
# =====================================================================
if [ -n "$session_id" ] && [ -f "/tmp/claude-goal-${session_id}.txt" ]; then
  goal_icon=$(cat "/tmp/claude-goal-${session_id}.txt" 2>/dev/null)
fi

# --- Subagent indicator (🤖) ---
# Counts all `claude` processes; shows 🤖 if more than 1 (self).
# Note: zombie/lingering processes may cause the icon to persist briefly
# after agents complete. This is acceptable — it's a soft "agents ran" signal.
# --- Agent mode: .agent field triggers two-row layout ---
is_agent=""
if [ -n "$agent" ] && [ "$agent" != "null" ] && [ "$agent" != "false" ]; then
  is_agent=1
  if [ -n "$agent_name" ] && [ "$agent_name" != "null" ]; then
    agent_label="${C_CYAN}${agent_name}${C_RESET}"
  else
    agent_label="${C_CYAN}agent${C_RESET}"
  fi
fi

# --- Session cost (colored at high spend) ---
cost_fmt=""
if [ -n "$cost_usd" ] && [ "$cost_usd" != "0" ]; then
  cost_raw=$(printf '%.2f' "$cost_usd" 2>/dev/null || echo "0")
  # Extract integer cents for threshold comparison
  cost_cents=$(echo "$cost_raw" | tr -d '.' | sed 's/^0*//' )
  cost_cents=${cost_cents:-0}
  if [ "$cost_cents" -ge 10000 ]; then
    cost_fmt="${C_RED}\$${cost_raw}${C_RESET}"
  elif [ "$cost_cents" -ge 5000 ]; then
    cost_fmt="${C_YELLOW}\$${cost_raw}${C_RESET}"
  else
    cost_fmt="\$${cost_raw}"
  fi
fi

# --- Shorten model name + effort level (only if not medium/default) ---
m=$(echo "$model" | sed 's/Claude //')
effort=$(jq -r '.effortLevel // empty' ~/.claude/settings.json 2>/dev/null)
if [ -n "$effort" ] && [ "$effort" != "medium" ]; then
  effort_short=$(echo "$effort" | cut -c1 | tr '[:lower:]' '[:upper:]')
  m="${m} ${C_DIM}[${effort_short}]${C_RESET}"
fi
if [ -n "$goal_icon" ]; then
  model_seg="${goal_icon} ${SEP} ${m}"
else
  model_seg="$m"
fi

# --- RTK token savings (cached 60s) ---
rtk_fmt=""
if command -v rtk >/dev/null 2>&1; then
  rtk_cache="/tmp/statusline-rtk-gain-$(echo "$cwd" | md5sum 2>/dev/null | cut -c1-8).json"
  if [ -f "$rtk_cache" ] && [ $((now_ts - $(stat -c %Y "$rtk_cache"))) -le 60 ]; then
    rtk_json=$(cat "$rtk_cache")
  else
    rtk_json=$(rtk gain --project --format json 2>/dev/null || true)
    [ -n "$rtk_json" ] && echo "$rtk_json" > "$rtk_cache"
  fi
  rtk_pct=$(echo "$rtk_json" | jq -r '.summary.avg_savings_pct // 0 | round | if . > 0 then . else empty end' 2>/dev/null)
  [ -n "$rtk_pct" ] && rtk_fmt=" ${C_DIM}↓${rtk_pct}%${C_RESET}"
fi

# --- Cost suffix (appended after model) ---
cost_seg=""
[ -n "$cost_fmt" ] && cost_seg=" ${SEP} ${cost_fmt}${rtk_fmt}"

# --- Current session cluster (LEFT): ctx / 5h / weekly / Fable ---
# Empty dots stay as same-size ⚪; the Fable dot is appended only when returned.
dots="${ctx_dot}${fh_dot}${wk_dot}${fable_dot}"

# --- Other (non-active) account cluster (RIGHT): its OWN 5h / weekly / Fable ---
# Context is per-session, so the other account has none → a hollow ◯ leads its
# set of four (◯ = "not tracked"). The rest come from cswap's numbers for that
# account; a missing 5h/weekly/Fable metric is ⚪.
other_cluster=""
if [ -n "$other_name" ]; then
  if [ "$other_fh_pct" = none ]; then other_fh_dot='◯'; else other_fh_dot=$(dot_5h "${other_fh_pct:-}"); fi
  other_cluster="◯${other_fh_dot}$(dot_week "${other_wk_pct:-}")$(dot_week "${other_fable_pct:-}")"
fi

# --- Far-right block: "○ <other account>  <its four circles>" ---
# The name is secondary (dropped first when tight); the other account's whole
# cluster is bonus info and is dropped entirely if it still won't fit — the
# current session's own circles always remain on the left.
name_part=""
[ -n "$other_name" ] && name_part="${C_DIM}○ ${other_name}${C_RESET}  "

emit() {  # $1 = left line, $2 = droppable name prefix, $3 = other-account circles
  local left="$1" name="$2" circles="$3" lw wfull wmin avail pad
  local rfull="${name}${circles}"
  if [ -z "$circles" ]; then
    printf '%b' "$left"
  elif [[ "${COLUMNS:-}" =~ ^[0-9]+$ ]] && [ "$COLUMNS" -gt 0 ]; then
    lw=$(vwidth "$left"); wfull=$(vwidth "$rfull"); wmin=$(vwidth "$circles")
    # Reserve a right-edge margin: wc -L (wcwidth) undercounts emoji-presentation
    # glyphs (⏱ ⟳ render as 2 cells, counted as 1) and the display area may be
    # slightly inset, so a line reaching column $COLUMNS wraps — and the one-row
    # statusline then shows only the wrapped tail. Staying margin-clear avoids it.
    # rc_reserve additionally keeps clear of the /rc remote-control footer pill.
    avail=$(( COLUMNS - RJUST_MARGIN - rc_reserve ))
    if [ $(( avail - lw - wfull )) -ge 1 ]; then
      pad=$(( avail - lw - wfull ));  printf '%b%*s%b' "$left" "$pad" '' "$rfull"
    elif [ $(( avail - lw - wmin )) -ge 1 ]; then
      pad=$(( avail - lw - wmin ));   printf '%b%*s%b' "$left" "$pad" '' "$circles"   # drop name, keep its circles
    else
      printf '%b' "$left"                                                             # too tight: drop the whole block
    fi
  else
    printf '%b %b' "$left" "$rfull"
  fi
}

# --- Final output (printf %b for ANSI escape interpretation) ---
if [ -n "$is_agent" ]; then
  # Two-row: this session IS an agent
  # Row 1: agent-name │ goal │ model │ $cost
  # Row 2: [current cluster] bar details │ dir ⎇ branch ... ○ other-account ⚪○○○
  printf '%b\n' "${agent_label} ${SEP} ${model_seg}${cost_seg}"
  emit "${dots} ${ctx_bar}${fh_detail}${wk_detail}${fable_detail}${err_part} ${SEP} ${dir}${gp}" "$name_part" "$other_cluster"
else
  # Single-row: normal session
  emit "${dots} ${ctx_bar}${fh_detail}${wk_detail}${fable_detail}${err_part} ${SEP} ${dir}${gp} ${SEP} ${model_seg}${cost_seg}" "$name_part" "$other_cluster"
fi
