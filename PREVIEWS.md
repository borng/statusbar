# Status Bar Previews (v6 — all metrics live via hooks)

Design: **D+B hybrid** — traffic light cluster with progressive disclosure.
Three dots give instant gut-check; details only surface when something needs attention.

Dot order: `[context][5-hour][weekly]`

## Architecture

```
┌─────────────────────┐     async hooks      ┌───────────────────┐     reads on
│  Claude Code CLI    │ ───────────────────→  │  /tmp/claude-*    │ ──→ refresh
│  (tool calls,       │  PostToolUse          │  session files    │
│   prompts,          │  PostToolUseFailure   └───────────────────┘
│   session events)   │  UserPromptSubmit              ↑
└─────────────────────┘  SessionEnd           ┌────────┴──────────┐
         │                                    │  lib/ aggregators  │
         │ pipes statusLine JSON              │  (cached scripts)  │
         ▼                                    └───────────────────┘
┌─────────────────────┐
│  statusline.sh      │ → formatted status line
└─────────────────────┘
```

### Data Sources

| Indicator       | Source | Trigger |
|-----------------|--------|---------|
| Context window  | statusLine JSON `.context_window.remaining_percentage` | Every refresh (built-in) |
| 5-hour window   | `/tmp/claude-5hr-log.txt` → `lib/aggregate-5hr.sh` | PostToolUse hook (async) |
| Weekly quota    | `~/.claude/stats-cache.json` → `lib/aggregate-weekly.sh` | Every refresh (cached 5min) |
| Error count     | `/tmp/claude-errors-<session>.txt` | PostToolUseFailure hook (async) |
| Session goal    | `/tmp/claude-goal-<session>.txt` | All hooks (dynamic — reflects current activity) |
| Git branch      | `git symbolic-ref` (fast file read) | Every refresh |
| Git worktree    | `git rev-parse --git-common-dir` vs `--git-dir` → 🌲 + name | Every refresh |
| Git dirty status | `git diff-index` + `ls-files` → `/tmp/statusline-git-dirty-*` | Cached 5s TTL |
| Session cost    | statusLine JSON `.cost.total_cost_usd` | Every refresh (built-in) |
| Lines changed   | statusLine JSON `.cost.total_lines_added/removed` | Every refresh (built-in) |
| Agent mode      | statusLine JSON `.agent.name` | Every refresh (built-in) |
| Subagent count  | `pgrep -c -P $PPID -f node` | Every refresh |
| Parallel count  | `pgrep` for claude node processes | Every refresh |
| Trend log       | `~/.claude/usage-trends.jsonl` | SessionEnd hook (sync flush) |

### Hooks (registered in `~/.claude/settings.json`)

| Hook Event | Script | Async? | Duty |
|------------|--------|--------|------|
| PostToolUse | `hooks/post-tool-use.sh` | Yes | Log timestamp for 5hr window + update goal from tool activity |
| PostToolUseFailure | `hooks/post-tool-use-failure.sh` | Yes | Log timestamp + increment error counter + flip goal to 🔍 |
| UserPromptSubmit | `hooks/user-prompt-submit.sh` | Yes | Update goal from prompt keywords |
| SessionEnd | `hooks/session-cleanup.sh` | No | Flush trends, prune 5hr log, clean /tmp |

### Cache Strategy

| Data | TTL | Reason |
|------|-----|--------|
| 5hr window | 60s | Changes quickly during bursts |
| Weekly quota | 300s | stats-cache updates ~daily |
| Error count | 0s | Single integer file read |
| Session goal | 0s | Updated by every hook (single file read) |
| Git dirty status | 5s | diff-index/ls-files expensive in large repos |

## Example Outputs

Separators (`│`) render as dim/gray with ANSI colors. Context bar is
green/yellow/red. Cost is dim(<$1)/yellow($1-5)/red(>$5). Lines changed
show green `+N` and red `-M`. Agent badge is cyan.

### 1. Fresh session, everything healthy — compact
```
🟢🔵🟢 █░░░░░░░░░ 13% │ playground ⎇ main │ Opus 4.6 │ $0.03
```

### 2. Mid-session, context warming — still compact
```
🟡🔵🟢 ████░░░░░░ 42% │ playground ⎇ main* │ Opus 4.6 │ $0.87 +42 -8
```

### 3. Early morning burn rate triggers 5h warning
Context fine, but 1 hour into window at 8am UTC (peak weight=1.0) and already at 38%.
Projects to ~190% by reset. `↗` = rate-based alert, not absolute threshold.
```
🟢🟡🟢 ██░░░░░░░░ 18% │ ⏱ 38% ↗ ⟳3.8h │ playground ⎇ main │ Opus 4.6 │ $0.42
```

### 4. Context hits the cliff, 5h entering danger zone
Context at 🟠 (55% cliff), 5h at 🟠 (60-69% danger zone):
```
🟠🟠🟢 █████░░░░░ 56% │ ⏱ 63% ⟳1.5h │ playground ⎇ main* │ Opus 4.6 │ $1.87 +156 -23
```

### 5. Heavy parallel usage, multiple warnings
3 sessions running, context red, 5h near hard block, weekly rate trending.
Weekly is only 52% absolute but ↗ burning fast during evening prime:
```
🔴🔴🟡 ████████░░ 82% │ ⏱ 89% ⟳24min │ 📅 52% ↗ ⟳4d │ ×3 playground ⎇ main* │ Opus 4.6 │ $3.21
```

### 6. Everything critical
```
🔴🔴🔴 █████████░ 91% │ ⏱ 92% ⟳18min │ 📅 88% ⟳12h │ ×5 playground ⎇ main*+ │ Opus 4.6 │ $4.50
```

### 7. With error rate spike (cascading bugs detected)
Only shows 💥 at 10+ errors (~3x the session average of 3):
```
🔴🟡🟢 ███████░░░ 68% │ ⏱ 55% ⟳1.8h │ 💥14 │ playground ⎇ main* │ 🔍 │ Opus 4.6 │ $2.13
```

### 8. With dynamic session goal tracker
Goal updates in real-time based on prompts, tool usage, and failures:

| Icon | Meaning  | Triggered by |
|------|----------|--------------|
| 🚀  | Deploy   | prompt keywords, bash deploy/push commands |
| 🧪  | Test     | prompt keywords, bash test commands |
| 🔍  | Debug    | prompt keywords, tool failures |
| 🔬  | Research | prompt keywords |
| ⚡  | Perf     | prompt keywords, bash benchmark commands |
| 🔧  | Refactor | prompt keywords |
| 🏗️  | Build    | prompt keywords, bash build commands |
| 👀  | Reading  | Read tool |
| 📂  | Finding  | Glob tool |
| 🔎  | Searching | Grep tool |
| ✏️  | Editing  | Write/Edit tools |
| 🌐  | Web      | WebSearch/WebFetch tools |
| 🔄  | Git      | bash git commands |
| 📦  | Deps     | bash install commands |

```
🟡🟢🟢 ████░░░░░░ 42% │ playground ⎇ main* │ 🚀 │ Opus 4.6 │ $0.87
🟢🟢🟢 ██░░░░░░░░ 15% │ ×2 myapp ⎇ feature/sms │ 🧪 │ Opus 4.6 │ $0.23 +18 -4
🟡🟢🟢 ████░░░░░░ 44% │ myapp ⎇ perf/sms-timing │ ⚡ │ Opus 4.6 │ $1.45
🔴🟡🟢 ███████░░░ 68% │ ⏱ 55% ⟳1.8h │ playground ⎇ main* │ 🔍 │ Opus 4.6 │ $2.80 +89 -31
```

### 9. Context progression through a full session
```
🟢🔵🟢 ██░░░░░░░░ 15% │ playground ⎇ main │ 🏗️ │ Opus 4.6 │ $0.12
🟡🟢🟢 ████░░░░░░ 42% │ playground ⎇ main* │ 🏗️ │ Opus 4.6 │ $0.87 +42 -8
🟠🟢🟢 █████░░░░░ 57% │ playground ⎇ main* │ 🏗️ │ Opus 4.6 │ $1.65 +98 -15
🔴🟡🟢 ███████░░░ 68% │ ⏱ 62% ⟳1.8h │ playground ⎇ main* │ 🏗️ │ Opus 4.6 │ $2.40 +156 -23
```

### 10. Kitchen sink — everything firing (single-row)
```
🔴🔴🟡 ████████░░ 83% │ ⏱ 93% ⟳12min │ 📅 55% ↗ ⟳3d │ 💥11 │ ×4 playground ⎇ main* │ 🚀 │ Opus 4.6 │ $4.31 +312 -89
```

### 11. Agent mode — two-row layout (auto when .agent is present)
```
[code-explorer] 🤖3 +167 -24 │ 🏗️ │ Opus 4.6 │ $1.87
🟡🟢🟢 ████░░░░░░ 42% │ ⏱ 48% ↗ ⟳2.1h │ ×4 statusbar ⎇ feat/auth*+
```

### 12. Agent mode — critical state
```
[code-explorer] 🤖2 +312 -89 │ 💥14 │ 🔍 │ Opus 4.6 │ $6.50
🔴🟠🟡 ████████░░ 82% │ ⏱ 63% ⟳48min │ 📅 71% ⟳3d │ ×3 statusbar ⎇ main*+
```

## Threshold Reference

### Context Window (5-tier)
Calibrated from 2,589 sessions: 55% partial-achievement rate, 8.9% full-achievement rate.
Scaled to auto-compact threshold (~16.5% remaining), not absolute zero.

| Range    | Dot | Meaning                                          |
|----------|-----|--------------------------------------------------|
| < 25%    | 🔵  | Barely started                                    |
| 25–39%   | 🟢  | Comfortable headroom for iterative work           |
| 40–54%   | 🟡  | Warming up — plan your remaining work             |
| 55–64%   | 🟠  | AT the cliff — 55% of sessions die here           |
| 65%+     | 🔴  | Wrap up current task or start new session         |

### 5-Hour Window (5-tier)
Hard rate limit — you want to USE quota, just not hit the wall.
Capacity: ~1,500 tool calls per 5hr window (conservative estimate from peak data).

| Condition                                | Dot | Shows ↗? |
|------------------------------------------|-----|----------|
| < 25% absolute AND rate projects < 70%   | 🔵  | —        |
| < 45% absolute AND rate projects < 80%   | 🟢  | Yes, if rate-triggered (abs < 25%) |
| < 60% absolute AND rate projects < 90%   | 🟡  | Yes, if rate-triggered (abs < 45%) |
| < 70% absolute AND rate projects < 95%   | 🟠  | Yes, if rate-triggered (abs < 60%) |
| ≥ 70% absolute OR rate projects ≥ 95%    | 🔴  | Yes, if rate-triggered (abs < 70%) |

### Weekly Quota (5-tier)
Longer runway, more forgiving thresholds.
Budget: ~101,000 messages per 7-day rolling window (recalibrated 2026-02-15 from
75% = ~75,871 msgs; previous 243k was 2.4x too high due to Opus token weight).
See [Rate Limit Data Accessibility](#rate-limit-data-accessibility) for calibration details.

| Condition                                | Dot | Shows ↗? |
|------------------------------------------|-----|----------|
| < 25% absolute AND rate projects < 70%   | 🔵  | —        |
| < 50% absolute AND rate projects < 80%   | 🟢  | Yes, if rate-triggered (abs < 25%) |
| < 65% absolute AND rate projects < 90%   | 🟡  | Yes, if rate-triggered (abs < 50%) |
| < 75% absolute AND rate projects < 95%   | 🟠  | Yes, if rate-triggered (abs < 65%) |
| ≥ 75% absolute OR rate projects ≥ 95%    | 🔴  | Yes, if rate-triggered (abs < 75%) |

### Error Rate
| Condition   | Display | Reasoning                                        |
|-------------|---------|--------------------------------------------------|
| < 10 errors | Hidden  | Avg session = 3 errors; below 10 is normal noise  |
| ≥ 10 errors | 💥N    | ~3x average = cascading failure territory          |

### Run Rate Projection (time-of-day aware)
An 8am burn at weight=1.00 projects aggressively because the next 4 hours
are also peak. A 3am burn at weight=0.59 is cushioned by the approaching
afternoon dead zone (weight=0.09).

| Time Block  | UTC Hours | Weight | Msgs/Hr Avg | % of Total |
|-------------|-----------|--------|-------------|------------|
| Morning     | 6–12      | 1.00   | 1,469       | 39.8%      |
| Evening     | 18–24     | 0.83   | 1,221       | 33.1%      |
| Night       | 0–6       | 0.59   | 863         | 23.4%      |
| Afternoon   | 12–18     | 0.09   | 137         | 3.7%       |

Peak hours within morning: 8-9 UTC = 3,245 msgs/hr (29% of daily volume in 2 hours).

### Parallel Sessions
| Condition    | Display | Reasoning                                  |
|--------------|---------|---------------------------------------------|
| 1 session    | Hidden  | Solo is default state                       |
| 2+ sessions  | ×N      | 1.9% of sessions overlap; burns quota faster |

## Trend Logging

On every SessionEnd, a JSONL line is appended to `~/.claude/usage-trends.jsonl`:

```json
{
  "session_id": "abc123",
  "ended_at": "2026-02-11T07:32:05Z",
  "reason": "other",
  "errors": 3,
  "goal": "🔍",
  "tool_uses": 47,
  "fh_window_snapshot": 312
}
```

This enables cross-session trend analysis — track error patterns, goal distribution,
and 5hr window peaks over time.

## File Layout

```
statusbar/
├── statusline.sh              # Main script — reads JSON stdin, outputs formatted line
├── hooks/
│   ├── post-tool-use.sh       # PostToolUse: logs timestamp + updates goal from tool activity
│   ├── post-tool-use-failure.sh # PostToolUseFailure: logs timestamp + error counter + goal→🔍
│   ├── user-prompt-submit.sh  # UserPromptSubmit: updates goal from prompt keywords
│   └── session-cleanup.sh     # SessionEnd: flush trends, prune, clean /tmp
├── lib/
│   ├── aggregate-5hr.sh       # Counts tool uses in last 5hrs (60s cache)
│   └── aggregate-weekly.sh    # Sums stats-cache.json last 7 days (300s cache)
├── PREVIEWS.md                # This file — architecture, examples, thresholds
├── usage-data/                # Calibration data (session analysis JSONs)
└── usage-data-latest/         # Updated calibration snapshot
```

### Data JSON Fields Used

From the official [statusLine docs](https://code.claude.com/docs/en/statusline):

| Field | Used for |
|-------|----------|
| `.workspace.current_dir` | Directory name, git info |
| `.model.display_name` | Model segment |
| `.context_window.remaining_percentage` | Context bar + dot |
| `.session_id` | Error/goal file lookup |
| `.cost.total_cost_usd` | Session cost display |
| `.cost.total_lines_added` | Lines-changed indicator |
| `.cost.total_lines_removed` | Lines-changed indicator |
| `.agent.name` | Agent badge + two-row trigger |
```

## Rate Limit Data Accessibility

Anthropic's real utilization percentages are returned as HTTP response headers
on every API call (`anthropic-ratelimit-unified-5h-utilization`,
`anthropic-ratelimit-unified-7d-utilization`, etc.). These are the exact
numbers shown by the `/usage` interactive command.

**Investigation (2026-02-11):** Exhaustive search confirmed this data is
**not externally accessible**:

| Source | Available? | Details |
|--------|:----------:|---------|
| PostToolUse hook JSON | No | Only tool_name/input/response — no rate limit fields |
| Debug logs (all categories) | No | Headers never logged at any debug level |
| Transcript JSONL | No | No rate limit fields in any entry type |
| `claude -p --output-format json` | No | Token usage/cost only, no utilization % |
| `claude -p --output-format stream-json` | No | Same — no rate limit events |
| Direct API with OAuth token | No | "OAuth authentication is currently not supported" |
| OAuth token exchange | No | Requires `org:create_api_key` scope (token has `user:inference`) |
| File persistence | No | Rate limit stored in-memory variable `WV`, never written to disk |

**Consequence:** We use `stats-cache.json` message counts as a proxy.
The weekly budget was recalibrated on 2026-02-15: 75% utilization ≈ 75,871 messages
→ budget ≈ 101,000 (previously 243,000 from 38,826 msgs = 16%, but that over-counted
because heavy Opus usage consumes far more tokens per message than Sonnet).
This is an approximation — Anthropic measures tokens, not messages.

The 5-hour window uses tool-call counting (~1,500 capacity estimate) which is
a rougher proxy since individual tool calls vary widely in token cost.

**Future fix:** If Anthropic exposes `anthropic-ratelimit-unified-*` values
in hook input JSON or CLI output, these proxies can be replaced with exact data.

## Hook Throttling

The PostToolUse hook fires on every tool call but throttles its heavy work
(goal detection with jq + grep) to run only every 3 minutes or 25 calls,
whichever comes first. The lightweight 5hr log append always runs.

| Parameter | Value | Rationale |
|-----------|-------|-----------|
| `COOLDOWN_SEC` | 180 | Goal icon doesn't need real-time updates |
| `COOLDOWN_CALLS` | 25 | Catch bursts even if they happen within 3 minutes |
| Throttle file | `/tmp/claude-hook-throttle.txt` | Format: `timestamp\|call_count` |

## Parked: Agent/Subagent Tracking (blocked on process lifecycle bug)

Everything below was built, tested, and removed. Ready to re-enable once the
Happy platform fixes the process lifecycle issue (agents complete but `claude`
processes linger indefinitely).

### What We Built & Tested

#### v1: Subagent Count via PPID (commit a9b8ef5)
```bash
# Count child processes of parent PID
pgrep -c -P $PPID -f node
```
**Result:** Found nothing. Subagents spawn as independent process trees
(`bash → happy → node → node → claude`), not as children of the parent's PPID.

#### v2: System-Wide Process Count (commit 39eb5e0)
```bash
total_claude=$(pgrep -c -x "claude" 2>/dev/null)
total_claude=${total_claude:-0}
subagent_count=$((total_claude - 1))  # subtract self
```
**Result:** Worked live — correctly showed `🤖3` when 3 agents were running.
But processes lingered after agents completed, showing stale counts indefinitely.

#### v3: Simple Presence Indicator (current, in statusline.sh)
```bash
total_claude=$(pgrep -c -x "claude" 2>/dev/null)
total_claude=${total_claude:-0}
if [ "$total_claude" -gt 1 ]; then
  sub_part=" 🤖"
fi
```
**Result:** Shows 🤖 when other claude processes exist. Softer claim than a count,
but still lingers due to the same lifecycle bug.

### Root Cause: Happy Platform Process Lifecycle

Tested 2026-02-16. Process tree for each subagent:
```
node (Happy wrapper)
  └── node (Happy inner)
        └── claude (Claude Code binary)
```

When an agent task completes:
- The agent reports completion to the parent session ✓
- The parent receives the result and continues ✓
- The `claude` process stays alive indefinitely ✗
- The parent `node` processes also stay alive ✗

This is a Happy platform issue, not Claude Code. In raw `claude` CLI without
Happy, the process would likely exit on task completion.

**Evidence:** 3 agents spawned, all reported complete, but `pgrep -c -x claude`
still showed 4 processes (1 parent + 3 lingering agents) minutes later.

### Display Variants We Had Working

**Subagent count (single-row):**
```
🟢🔵🟢 █░░░░░░░░░ 13% │ 🤖3 statusbar ⎇ main │ Opus 4.6 │ $0.87
```

**Parallel session count:**
```
🟢🔵🟢 █░░░░░░░░░ 13% │ ×4 statusbar ⎇ main │ Opus 4.6 │ $0.87
```

**Agent badge two-row (for subagent sessions with .agent field):**
```
[code-explorer] 🤖3 │ 🏗️ │ Opus 4.6 │ $1.87
🟡🟢🟢 ████░░░░░░ 42% │ ×4 statusbar ⎇ feat/auth*+
```

### Code to Restore (drop into statusline.sh)

When the lifecycle bug is fixed, replace the simple 🤖 indicator with:

```bash
# --- Subagent count ---
total_claude=$(pgrep -c -x "claude" 2>/dev/null)
total_claude=${total_claude:-0}
subagent_count=$((total_claude - 1))
[ "$subagent_count" -lt 0 ] && subagent_count=0

if [ "$subagent_count" -ge 1 ]; then
  sub_part=" 🤖${subagent_count}"
else
  sub_part=""
fi

# --- Parallel session count (includes self) ---
if [ "$total_claude" -gt 1 ]; then
  par_part=" ×${total_claude}"
else
  par_part=""
fi
```

Wire into output:
- Single-row: `${SEP}${par_part}${sub_part} ${dir}${gp}`
- Two-row row 1: `${agent_badge}${sub_part}`
- Two-row row 2: `${SEP}${par_part} ${dir}${gp}`

### Future: Per-Subagent Goal Icons

**Goal:** Show what each subagent is doing instead of just a count.
`🤖3` → `🤖 🔍🧪🏗️`

**Approach:** Read all `/tmp/claude-goal-*.txt` files, exclude own session_id,
display the collected icons. Cheap (~0.5ms) but shows goals from ALL claude
sessions on the machine, not just our subagents.

**Proper fix requires:**
1. **Registration hook:** Subagents write to `/tmp/claude-subagents-<parent_session>.txt`
2. **Parent session_id propagation:** via env var `CLAUDE_PARENT_SESSION=<id>`,
   or file-based: parent writes `/tmp/claude-parent-<pid>.txt`
3. **Statusline reads registry:** `kill -0 <pid>` for liveness, then read each goal
4. **SessionEnd cleanup:** Unregister from parent's registry

**Blockers:**
- No session-start hook (earliest is UserPromptSubmit or PostToolUse)
- Parent session_id not in hook JSON (would need PPID-based file lookup)
- Process lifecycle bug makes liveness checks unreliable anyway

**Cost if implemented:** ~0.5ms per refresh for 5 subagents. Zero token cost.

## Future: Localhost Dev Server Link

**Goal:** If a local dev server is running (e.g. `http://localhost:3000`), show the
full URL on a second row below the main statusline so it's clickable in any terminal.

Plain `http://` URLs are auto-linked in most terminals (Windows Terminal, VS Code,
iTerm2, etc.) unlike OSC 8 escape sequences which have spotty support.

### Detection Options

1. **Convention file:** Dev server writes its URL to a known file like
   `/tmp/claude-devserver-<session_id>.txt` or `.devserver-url` in the project root.
2. **Port scan:** Check common ports (3000, 5173, 8080) with `curl -s --max-time 0.1`.
   Fast but adds ~100ms per port checked.
3. **Process grep:** `lsof -iTCP -sTCP:LISTEN -P` to find listening ports owned by
   the current user. More reliable but heavier.

### Display

When detected, append a second line:
```
🟢🔵🟢 ████░░░░░░ 42% │ statusbar ⎇ main │ 🏗️ │ Opus 4.6 │ $0.87
🌐 http://localhost:3000
```

The URL dies when the server stops — naturally self-cleaning.

### Notes

- OSC 8 hyperlinks (`\e]8;;URL\a`) were tested and failed on WSL2/Windows Terminal.
  Plain URLs are the pragmatic choice.
- Should be cached (5-10s TTL) to avoid per-refresh overhead.

## Graceful Degradation

Every data source is optional. Missing file = empty variable = stub behavior:

| Missing | Effect |
|---------|--------|
| No 5hr log | 5hr dot shows ⚪, collapses from display |
| No stats-cache | Weekly dot shows ⚪, collapses from display |
| Both missing | Single context dot only (original v1 behavior) |
| No error file | Error indicator hidden |
| No goal file | Goal indicator hidden |
| No session_id in JSON | Error + goal indicators hidden |
| No cost in JSON | Cost segment hidden |
| No .agent in JSON | Single-row layout, no badge |
