# Pulse Bridge: Replace Proxy Metrics with Real API Data

**Date:** 2026-03-15
**Status:** Approved
**Scope:** Replace measuring only — keep existing statusline.sh display/formatting

## Problem

statusline.sh uses proxy metrics for 5hr and weekly usage:
- **5hr:** Counts tool-call timestamps in `/tmp/claude-5hr-log.txt`, divides by estimated capacity (~1,500). Rough.
- **Weekly:** Sums `messageCount` from `~/.claude/stats-cache.json` over 7 days, divides by calibrated budget (80,000). Approximate.

claude-pulse (`claude_status.py`) already fetches **real utilization percentages** from the Anthropic OAuth API (`/api/oauth/usage`), plus computes velocity and runway from history samples.

## Solution

Call claude-pulse's measuring logic from statusline.sh via a new `--json` output mode.

## Changes

### 1. `claude_status.py` — add `--json` flag

**Location:** After existing `--hide` handler in `main()`

Outputs:
```json
{
  "version": 1,
  "five_hour": {
    "utilization": 42,
    "resets_at": "2026-03-15T15:00:00Z",
    "reset_in": "2h 15m"
  },
  "seven_day": {
    "utilization": 28,
    "resets_at": "2026-03-20T00:00:00Z",
    "reset_in": "4d 16h"
  },
  "velocity": 1.3,
  "runway": "~3h 20m"
}
```

**Fields:**
- `version` — integer, incremented on breaking changes. statusbar checks this.
- `five_hour.utilization` — real 5hr window usage % (0-100) from API
- `five_hour.resets_at` — ISO 8601 timestamp when window resets
- `five_hour.reset_in` — human-readable countdown ("2h 15m", "45m")
- `seven_day.*` — same structure for weekly
- `velocity` — float, usage %/min over last 5 minutes. `null` if insufficient data.
- `runway` — string like "~3h 20m", or `null` if flat/declining usage

**Implementation:**
- Reuses `get_credentials()`, `fetch_usage()` (with existing 60s cache)
- Calls `_read_history()`, `_compute_velocity()`, `_estimate_runway()`
- Calls `format_reset_time()` for `reset_in` fields
- Calls `_append_history()` to maintain history samples
- Marked with `# EXTERNAL CONTRACT — statusbar depends on this` comment block

**Error handling:**
- No credentials → `{"version": 1, "error": "no_credentials"}`
- API failure → `{"version": 1, "error": "api_error", "message": "..."}`
- Always exits 0 (statusbar treats missing/error JSON as graceful degradation)

### 2. `lib/pulse-bridge.sh` — thin bash wrapper

**Purpose:** Call claude_status.py, cache output, handle failures.

**Cache:** `/tmp/claude-pulse-bridge.json` with 60s TTL (aligns with claude-pulse's own cache, no double overhead).

**Logic:**
1. Check cache age. If < 60s, output cached JSON and exit.
2. Call `python3 /workspaces/playground/tools/claude-pulse/claude_status.py --json`
3. Validate: output is valid JSON with `"version": 1`
4. On success: write to cache, output JSON
5. On failure: output `{}` (statusline.sh treats empty as ⚪)

### 3. `statusline.sh` — swap data sources

**Replace:**
- Lines 186-236 (5-hour section): call `pulse-bridge.sh`, read `five_hour.utilization` and `five_hour.reset_in`
- Lines 241-279 (weekly section): read `seven_day.utilization` and `seven_day.reset_in`

**Add:**
- Velocity indicator: show `↗` when `velocity > 2.0` (replaces the bash run-rate projection)
- Runway display: show runway string when session usage >= 45% and runway is non-null

**Remove:**
- Time-of-day weight logic (lines 133-143) — no longer needed, real data replaces projection
- Run-rate projection math in 5hr section — velocity from API replaces this

**Keep unchanged:**
- Context window logic (lines 145-181)
- Error tracking (lines 282-296)
- Goal tracking (lines 298-305)
- Git integration (lines 107-131)
- Cost display (lines 322-336)
- Agent mode / two-row layout (lines 307-365)
- Dot color thresholds (same 5-tier rainbow, same breakpoints)
- Progressive disclosure behavior

### 4. `lib/test-pulse-bridge.sh` — contract validation

Validates the JSON shape returned by `claude_status.py --json`:
- Has `version` field equal to 1
- Has `five_hour.utilization` (number 0-100)
- Has `seven_day.utilization` (number 0-100)
- Has `velocity` (number or null)
- Has `runway` (string or null)
- Reset fields present and parseable

Run after any claude-pulse update to catch breaking changes.

### 5. Files NOT modified

- `lib/aggregate-5hr.sh` — kept in repo, no longer called by statusline.sh
- `lib/aggregate-weekly.sh` — kept in repo, no longer called by statusline.sh
- `hooks/post-tool-use.sh` — still logs timestamps (useful for other analysis)
- `hooks/post-tool-use-failure.sh` — unchanged
- `hooks/user-prompt-submit.sh` — unchanged
- `hooks/session-cleanup.sh` — unchanged

## Durability

- `# EXTERNAL CONTRACT` comment block in claude_status.py above --json handler
- `"version": 1` field in output — pulse-bridge.sh checks this
- `test-pulse-bridge.sh` validates JSON shape after claude-pulse updates
- Graceful degradation: any failure → ⚪ dots, same as today's missing-data behavior

## Data Flow

```
Anthropic OAuth API
        │
        ▼
claude_status.py --json  (fetch + cache 60s + compute velocity/runway)
        │
        ▼
lib/pulse-bridge.sh      (call python, cache 60s, validate version)
        │
        ▼
statusline.sh            (jq to extract fields, same dot/bar/detail rendering)
```
