# Bug Reports

## BUG-001: Happy Platform — Agent Processes Linger After Task Completion

**Filed:** 2026-02-16
**Status:** Open
**Severity:** Medium — causes stale UI indicators, wastes system resources
**Component:** Happy platform process management (not Claude Code itself)

### Summary

When Claude Code subagents are spawned via the Task tool, the underlying `claude`
processes never terminate after the agent's task completes. The agent reports
completion to the parent session, but the OS process tree stays alive indefinitely.

This makes process-based agent detection (`pgrep`) unreliable for statusline
display — counts remain stale long after agents finish their work.

### Reproduction Steps

1. Start a Claude Code session via Happy
2. Spawn 3 background subagents using the Task tool:
   ```
   Task(subagent_type=Explore, run_in_background=true, ...)
   ```
3. Wait for all 3 agents to report completion
4. Check process count:
   ```bash
   pgrep -c -x "claude"   # Expected: 1 (self only)  Actual: 4
   pgrep -ax "claude"      # All 4 PIDs still alive
   ```

### Observed Process Tree (per subagent)

```
node (Happy wrapper, PID e.g. 50166)
  └── node (Happy inner, PID e.g. 50175)
        └── claude (Claude Code binary, PID e.g. 50229)
```

All three layers remain alive after agent task completion.

### Evidence

```
$ ps -eo pid,ppid,etime,comm | grep claude
50229 50175    03:51:28 claude    ← parent session (expected)
58403 58354       40:43 claude    ← agent — completed, still alive
94106 62191    02:40:34 claude    ← agent — completed, still alive
97869 97823       11:07 claude    ← agent — completed, still alive

$ ps -eo pid,ppid,comm | awk '$1==50175 || $1==58354 || $1==62191 || $1==97823'
50175 50166 node    ← Happy wrapper for parent
58354 58347 node    ← Happy wrapper for agent (should be dead)
62191 62184 node    ← Happy wrapper for agent (should be dead)
97823 97816 node    ← Happy wrapper for agent (should be dead)
```

All agents had reported task completion with full results. The parent session
received their output and continued working. But no process cleanup occurred.

### Expected Behavior

When a subagent's Task completes:
1. Agent sends final result to parent ✓ (this works)
2. Agent's `claude` process exits ✗ (does NOT happen)
3. Happy's `node` wrapper processes exit ✗ (does NOT happen)
4. `pgrep -c -x "claude"` decrements accordingly ✗

### Actual Behavior

Step 1 works. Steps 2-4 never happen. The entire `node → node → claude` tree
persists until the parent session ends (or the machine reboots).

### Impact

- **Stale statusline indicators:** `pgrep -c -x "claude"` returns inflated count,
  making 🤖 and ×N indicators unreliable. We had to remove accurate agent counting
  from the statusline and fall back to a soft "agents may have run" indicator.
- **Resource waste:** Each lingering agent holds memory for the `claude` binary
  plus two `node` wrapper processes.
- **Confusing UX:** Built-in Claude Code statusbar shows "3 local agents" accurately
  (it tracks sessions internally), but any external tooling using process detection
  gets wrong numbers.

### Workaround

Current statusline uses a simple presence check instead of a count:
```bash
total_claude=$(pgrep -c -x "claude" 2>/dev/null)
if [ "$total_claude" -gt 1 ]; then
  sub_part=" 🤖"  # just a flag, no count
fi
```
This accepts staleness — the 🤖 may linger after agents finish, but it's a softer
claim than showing an exact count that's wrong.

### Fix Needed (in Happy platform)

When a Task tool subagent completes:
1. Happy should send SIGTERM to the `claude` child process
2. Then clean up its own `node` wrapper processes
3. Or: expose a callback/hook so the parent can trigger cleanup

Alternatively, expose an `agent_count` or `local_agents` field in the statusline
JSON input — the built-in bar already has this data internally.

### Related

- See `PREVIEWS.md` → "Parked: Agent/Subagent Tracking" for full history of
  approaches tried (PPID-based, system-wide count, simple presence flag)
- Claude Code's built-in statusbar correctly shows "3 local agents" because it
  tracks sessions internally, not via process detection
