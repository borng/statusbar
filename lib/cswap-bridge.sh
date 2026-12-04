#!/bin/bash
# Bridge to claude-swap (cswap): derives the current account's Fable usage and
# the *other* (non-active) account's name for the status line.
#
# Output (compact JSON, or {} when unavailable):
#   {"credMtime":N,"activeFhPct":N|"none","fablePct":N,"fableCountdown":"..",
#    "otherName":"..","otherFhPct":N,"otherWkPct":N,"otherFablePct":N}
# fablePct/fableCountdown are the ACTIVE account's Fable cap (current session's
# 4th circle). The other* fields are the non-active account's own 5h / weekly /
# Fable numbers, for its separate circle cluster on the right. credMtime is read
# back on the cache-hit path to detect swaps.
#
# Caching contract (per the goal): the cswap call is expensive-ish (~90ms + a
# possible network round-trip), so the derived values are cached and only
# refreshed when EITHER:
#   (a) the cache is older than 10 minutes, OR
#   (b) a swap happened — detected cheaply via the mtime of Claude's
#       credentials file, which cswap rewrites on every account switch.
# On refresh failure we serve the stale cache (never blank on a transient error).

CACHE="/tmp/statusline-cswap.json"
TTL=600  # 10 minutes
CRED="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"

# Serve the last good cache on any transient failure — never blank.
serve_stale() { [ -f "$CACHE" ] && cat "$CACHE" || echo '{}'; }

now=$(date +%s)
cred_mtime=$(stat -c %Y "$CRED" 2>/dev/null || echo 0)

# --- Serve cache when fresh AND no swap since it was written ---
if [ -f "$CACHE" ]; then
  cached_fetch=$(stat -c %Y "$CACHE" 2>/dev/null || echo 0)
  cached_cred=$(jq -r '.credMtime // 0' "$CACHE" 2>/dev/null || echo 0)
  age=$(( now - cached_fetch ))
  if [ "$age" -lt "$TTL" ] && [ "$cred_mtime" = "$cached_cred" ]; then
    cat "$CACHE"
    exit 0
  fi
fi

# --- Refresh path ---
if ! command -v cswap >/dev/null 2>&1; then
  serve_stale; exit 0
fi

raw=$(timeout 8 cswap --list --json 2>/dev/null)
if [ -z "$raw" ]; then
  serve_stale; exit 0
fi

# Derive: active account's Fable scoped entry + first non-active account's name.
derived=$(printf '%s' "$raw" | jq -c --argjson cm "$cred_mtime" '
  (.accounts // []) as $a
  | ($a | map(select(.active == true)) | .[0]) as $act
  | ($a | map(select(.active != true)) | .[0]) as $oth
  | ($act.usage.scoped // [] | map(select(.name == "Fable")) | .[0]) as $afab
  | ($oth.usage.scoped // [] | map(select(.name == "Fable")) | .[0]) as $ofab
  | def pct(v): (v // null) | if . then floor else null end;
    # "none" = the account has weekly usage but no 5h window (e.g. Ultra) → ◯.
    # Requires sevenDay so an error-only/partial usage object stays "no data".
    def no5h(acct): if acct.usage.sevenDay != null and acct.usage.fiveHour == null then "none"
                    else pct(acct.usage.fiveHour.pct) end;
    {
      credMtime: $cm,
      activeFhPct: no5h($act),
      fablePct: pct($afab.pct),
      fableCountdown: ($afab.countdown // null),
      otherName: ( ($oth.email // null) | if . then split("@")[0] else null end ),
      otherFhPct: no5h($oth),
      otherWkPct: pct($oth.usage.sevenDay.pct),
      otherFablePct: pct($ofab.pct)
    }
' 2>/dev/null)

if [ -n "$derived" ] && [ "$derived" != "null" ]; then
  printf '%s' "$derived" > "$CACHE"
  printf '%s\n' "$derived"
else
  serve_stale
fi
