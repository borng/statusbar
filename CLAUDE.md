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
rm -f /tmp/statusline-git-dirty-* /tmp/claude-pulse-bridge.json
```

## Install / uninstall

`./install.sh` and `./uninstall.sh` are the only sanctioned ways to wire/unwire `~/.claude/settings.json`. Both back up the file first and roll back on JSON-validation failure. **Do not hand-edit `~/.claude/settings.json` to add this tool** — use the scripts.

## Architecture

- `statusline.sh` — single renderer; reads stdin JSON from Claude Code
- `lib/pulse-bridge.sh` — calls out to external `claude-pulse` for real 5h/weekly quota numbers; cached 60s
- `lib/aggregate-*.sh` — local rate-limit log aggregation
- `hooks/post-tool-use.sh` (async) — appends timestamps to `/tmp/claude-5hr-log.txt`
- `hooks/post-tool-use-failure.sh` — friction counters
- `hooks/user-prompt-submit.sh` — captures session goal text
- `hooks/session-cleanup.sh` — temp-state cleanup

## Gotchas

- **Hard-coded path** in `lib/pulse-bridge.sh` (`/workspaces/playground/tools/claude-pulse/...`) — script silently no-ops if missing, but adjust for new environments.
- **`printf '%b'` does not re-escape `%`** — use `%` (not `%%`) inside variables that get substituted into a `%b` format. The `%%` escape only applies when the string IS the format string.
- **Git dirty-status cache** lives at `/tmp/statusline-git-dirty-<md5>` with a 5s TTL. If your statusbar feels stale, that's the file.
- **Worktree indicator** (`🌲 <name>`) shows in the git segment only when in a *linked* worktree (git-dir ≠ common-dir) **and** the worktree's top-level dir name differs from the dir already shown (`$dir`). Identical names are suppressed to avoid displaying the name twice.
- **Threshold calibration** at the top of `statusline.sh` was derived from a 2,589-session / 22,141-message dataset. Don't casually tweak the cutoffs — they encode real distribution data.

## Privacy / what NOT to commit

`usage-data/`, `usage-data-latest/`, and `.claude/` are gitignored. They contain real session history (session goals, project names, friction events). Never `git add -f` these paths.
