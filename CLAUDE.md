# statusbar — Claude Code project notes

A bash-driven custom status line for Claude Code. Renderer is `statusline.sh`; supporting hooks live in `hooks/`; data feeds live in `lib/`.

## Dev loop

Render once with synthetic statusLine input:

```bash
echo '{"workspace":{"current_dir":"'$PWD'"},"model":{"display_name":"Opus 4.7"},"context_window":{"remaining_percentage":80},"session_id":"test","cost":{"total_cost_usd":0.42}}' \
  | bash statusline.sh; echo
```

Clear caches when iterating on git/cost segments:

```bash
rm -f /tmp/statusline-git-dirty-* /tmp/claude-pulse-bridge.json /tmp/statusline-cswap.json
```

To exercise the real 5h/weekly/Fable path, include `rate_limits` in the synthetic input, e.g. `..."rate_limits":{"five_hour":{"used_percentage":40,"resets_at":9999999999},"seven_day":{"used_percentage":13,"resets_at":9999999999}}`, and set `COLUMNS` to test right-justification.

## Install / uninstall

`./install.sh` and `./uninstall.sh` are the only sanctioned ways to wire/unwire `~/.claude/settings.json`. Both back up the file first and roll back on JSON-validation failure. **Do not hand-edit `~/.claude/settings.json` to add this tool** — use the scripts.

## Architecture

- `statusline.sh` — single renderer; reads stdin JSON from Claude Code
- **Usage data sources (in priority order):**
  1. **stdin `rate_limits`** — real 5h (`rate_limits.five_hour`) and weekly (`rate_limits.seven_day`) usage that Claude Code pipes in directly (CC v2.1.80+). `used_percentage` + `resets_at` (unix ts). This is the primary source — no subprocess, no network.
  2. `lib/pulse-bridge.sh` — fallback to external `claude-pulse` only when stdin carries no `rate_limits` (older CC); cached 60s.
- `lib/cswap-bridge.sh` — derives the **Fable** per-model cap (4th circle) and the **other (non-active) account's** email prefix from `cswap --list --json`. stdin has no per-model data, so Fable always comes from here. Cached at `/tmp/statusline-cswap.json`; refreshed only when >10min old **or** a swap is detected (mtime change on `~/.claude/.credentials.json`).
- `hooks/post-tool-use.sh` (async) — appends timestamps to `/tmp/claude-5hr-log.txt`, consumed only by `session-cleanup.sh`'s per-session trend metrics (no longer drives the statusline)
- `hooks/post-tool-use-failure.sh` — friction counters (💥 segment)
- `hooks/session-cleanup.sh` — flushes trend summary + temp-state cleanup
- Removed 2026-07-09: the local 5h tool-call heuristic (`lib/aggregate-5hr.sh`, `lib/aggregate-weekly.sh`) — superseded by stdin `rate_limits`; and the `UserPromptSubmit` goal-capture hook (`hooks/user-prompt-submit.sh`) — use `/goal` instead.

## Gotchas

- **Hard-coded path** in `lib/pulse-bridge.sh` (`/workspaces/playground/tools/claude-pulse/...`) — script silently no-ops if missing, but adjust for new environments.
- **`printf '%b'` does not re-escape `%`** — use `%` (not `%%`) inside variables that get substituted into a `%b` format. The `%%` escape only applies when the string IS the format string.
- **Git dirty-status cache** lives at `/tmp/statusline-git-dirty-<md5>` with a 5s TTL. If your statusbar feels stale, that's the file.
- **Worktree indicator** (`🌲 <name>`) shows in the git segment only when in a *linked* worktree (git-dir ≠ common-dir) **and** the worktree's top-level dir name differs from the dir already shown (`$dir`). Identical names are suppressed to avoid displaying the name twice.
- **Threshold calibration** at the top of `statusline.sh` was derived from a 2,589-session / 22,141-message dataset. Don't casually tweak the cutoffs — they encode real distribution data.
- **Two dot clusters.** LEFT = the **current session**: `ctx / 5h / weekly / Fable` (ctx from stdin `context_window`, 5h+weekly from stdin `rate_limits`, Fable from the cswap *active* account). Each empty datum is a same-size `⚪`, except Fable which is appended only when returned (so 3 or 4 dots). RIGHT = the **other (non-active) cswap account's** own set of 4, built by `dot_5h`/`dot_week` from its cswap numbers: `◯` (hollow — context is per-session, so it's "not tracked" for the other account) + its 5h + weekly + Fable; a missing 5h/weekly/Fable metric is `⚪`. **Hollow `◯` in the 5h slot** = the account has usage data but no 5h window (Ultra): requires cswap to report the account's usage with `sevenDay` but no `fiveHour` (bridge emits `activeFhPct`/`otherFhPct: "none"`); for the current session stdin must also have `seven_day` but no `five_hour` (stdin alone can drop a window transiently, so it never triggers ◯ by itself). Note `◯` is display-width 1 (vs 2 for the filled dots), but the right-justify math measures the cluster width dynamically so it stays aligned. `dot_5h`/`dot_week` are the single source of the calibrated thresholds — both clusters share them.
- **Far-right block** = `○ <other-account-prefix>  <its four circles>`, right-justified to `$COLUMNS` (Claude Code exports it as an env var, v2.1.153+ — **not** in the stdin JSON). `vwidth()` measures display width via `wc -L` after stripping ANSI (colored emoji = 2 cells; ⏱/⟳/⎇ count as 1, matching wcwidth). `RJUST_MARGIN` (top of script) keeps the line clear of column `$COLUMNS` so wcwidth undercounting can't make it wrap (a wrap hides the whole left cluster, since the statusline shows one row). Drop order when tight: the name first (keep the other account's circles), then the whole right block (the current-session circles on the left always survive).
- **Fetch a real stdin payload** for schema work by temporarily adding `printf '%s' "$input" > /tmp/dump.json` after `input=$(cat)` — a live render (you're inside one) writes the actual Claude Code JSON, incl. `rate_limits`. Remove the line after.
- **Context bar** = 10 cells with the token count (`context_window.current_usage` input + cache writes + cache reads; `total_input_tokens` is a session total, fallback only; formatted `89k`/`1.2M`) overlaid from the first cell: label chars inside the fill are light gray on a background block of the bar color, label chars past the fill are in the bar color; other filled cells are `█`, empty cells `░`.
- **Bar % follows Claude Code's `remaining_percentage`, not tokens ÷ `context_window_size`** (user's decision, 2026-12-04). CC's % already counts the whole context (system prompt, tools, memory, skills), so a fresh session starts near 10%, not 0. It is measured against CC's *auto-compact window* (`/context` → "Auto-compact window: auto (400k tokens)" on Opus 5.5), not the 1M `context_window_size`. The script derives that window dynamically (tokens ÷ used%, once used% ≥ 10) and puts 100% at window − the fixed 33k autocompact buffer (`AUTOCOMPACT_BUFFER_TOKENS`). On 400k that is ~367k. Red (scaled u ≥ 65) lands near ~238k there, so it never goes red before 200k (user requirement).
- **Context bar colors are true-color RGB matching the dot's emoji** (`bar_rgb` per tier), not ANSI 16 colors. Theme palettes remap those (ANSI yellow rendered khaki next to a 🟡), so they never matched the dot.
- **Never `IFS=$'\t' read` positional fields that can be empty** — tab is IFS-whitespace, so empties collapse and later fields shift left (this once showed weekly usage in the 5h slot on Ultra). Join with `\u001f` in jq and read with `IFS=$'\x1f'`.

## Privacy / what NOT to commit

`usage-data/`, `usage-data-latest/`, and `.claude/` are gitignored. They contain real session history (session goals, project names, friction events). Never `git add -f` these paths.
