# statusbar

A custom status line for [Claude Code](https://docs.claude.com/en/docs/claude-code) — a single-row glanceable readout of context window, rate-limit windows, working directory, git status, model, and session cost.

```
🔵🔵🟡🔵 89k░░░░░░░ 24% │ ⏱⟳3h 44m │ 📅 58% ⟳3h 44m │ statusbar ⎇ main+ +30 -103 │ Opus 4.7 │ $0.42 ↓75%
```

## What you get

| Segment | Meaning |
| --- | --- |
| `🔵🔵🟡🔵` | Traffic-light cluster: context · 5h quota · weekly quota · Fable cap (Fable only with `cswap`). `⚪` = no data; `◯` in the 5h slot = the plan has no 5-hour window (e.g. Ultra) |
| `89k░░░░░░░ 24%` | Context bar with the current token count overlaid; the filled part is a solid block of the bar color. The % is scaled so 100% = the auto-compact point |
| `⏱⟳3h 44m` | Time until 5-hour rate-limit window resets |
| `📅 58% ⟳3h 44m` | Weekly quota used + reset countdown |
| `statusbar` | Working directory (basename) |
| `⎇ main+ +30 -103` | Git branch · `+` untracked · green inserts · red deletes |
| `Opus 4.7` | Model in use (with `[H]`/`[L]` if effort isn't medium) |
| `$0.42` | Session cost so far ($dim < $1, $yellow $1-5, $red > $5) |
| `↓75%` | RTK token-savings (only if [rtk](https://github.com/rtk-ai/rtk) is installed) |

When the session is itself a sub-agent, the layout splits into two rows so the agent name and goal get top billing.

Thresholds are calibrated from a 2,589-session, 22,141-message dataset — see the comment block at the top of `statusline.sh` for the full rationale (peak hours, projected vs. absolute quota, friction events, etc.).

## Requirements

- Bash 4+, `jq`, `git`
- [Claude Code](https://docs.claude.com/en/docs/claude-code) installed and writable `~/.claude/settings.json`

### Optional: claude-pulse (legacy quota fallback)

Claude Code v2.1.80+ pipes real 5h/weekly usage (`rate_limits`) into the status line, so you don't need this. It is only consulted on older Claude Code that sends no `rate_limits`; without either, the 5h and weekly segments stay blank and everything else still works.

```bash
curl -fsSL https://raw.githubusercontent.com/NoobyGains/claude-pulse/main/install.sh | sh
```

By default this installs to `~/.claude-pulse/`. After install, point `lib/pulse-bridge.sh` at your `claude_status.py` — edit the `PULSE_SCRIPT` variable at the top of that file:

```bash
PULSE_SCRIPT="$HOME/.claude-pulse/claude_status.py"
```

Upstream: <https://github.com/NoobyGains/claude-pulse>

### Optional: rtk (token-savings indicator)

The `↓N%` segment after session cost only appears if [rtk](https://github.com/rtk-ai/rtk) is on `$PATH`:

```bash
brew install rtk   # macOS / Linuxbrew
```

Upstream: <https://github.com/rtk-ai/rtk>

## Install

```bash
git clone https://github.com/<your-user>/statusbar.git
cd statusbar
./install.sh
```

`install.sh` is idempotent: it backs up `~/.claude/settings.json` to `settings.json.bak`, validates every JSON write with `jq empty`, and auto-restores on failure. It registers:

- The `statusLine` command pointing at `statusline.sh`
- `PostToolUse` hook (async) — appends a timestamp to `/tmp/claude-5hr-log.txt` for rate-limit counting
- `PostToolUseFailure` hook — counts friction events
- `UserPromptSubmit` hook — captures the per-session goal text shown in the bar
- `SessionEnd` hook — cleans up temp state

Restart Claude Code for the change to take effect.

## Uninstall

```bash
./uninstall.sh
```

Removes the four hooks and the `statusLine` command, restoring `settings.json` from the backup if anything goes wrong.

## Customising

- **Thresholds**: top of `statusline.sh` — every color cutoff is documented inline with the data behind it.
- **Layout**: search for `printf '%b'` near the bottom of the file. Swap segments around freely.
- **Colors**: `C_DIM`, `C_GREEN`, `C_YELLOW`, `C_RED`, etc. defined near the top.
- **Cache TTLs**: git dirty status (5s), pulse bridge (60s), RTK (60s) — tune in their respective sections.

## Development

```bash
# Render once with synthetic input
echo '{"workspace":{"current_dir":"'$PWD'"},"model":{"display_name":"Opus 4.7"},"context_window":{"remaining_percentage":80},"session_id":"test","cost":{"total_cost_usd":0.42}}' \
  | bash statusline.sh; echo

# Tail the 5h rate-limit log
tail -f /tmp/claude-5hr-log.txt

# Dump the pulse bridge cache
cat /tmp/claude-pulse-bridge.json | jq
```

## Usage governor (long multi-agent runs)

`statusline-governor.sh` wraps `statusline.sh` to tee the live `rate_limits` JSON
to `/tmp/claude-rate-limits.txt`, so a long Workflow / `/loop` / Agent-batch run
can **pause before the 5-hour cap and auto-resume after reset** instead of dying
mid-flight. Point `statusLine` at the wrapper (it still renders this bar). Full
mechanism + the repo-agnostic resume strategy: **[`USAGE_GOVERNOR.md`](USAGE_GOVERNOR.md)**.

## License

MIT — do whatever, no warranty.
