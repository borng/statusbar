# Usage Governor — pause long multi-agent runs before the cap, auto-resume after reset

`statusline-governor.sh` is a thin **wrapper** around `statusline.sh`. It exists
to solve one problem:

> Long multi-agent runs (Workflow fan-outs, `/loop`, big Agent batches) **die
> when you hit the Claude 5-hour usage cap mid-flight** — and they die *badly*:
> the rate-limited agent returns the error string as its "result", which poisons
> any downstream stage and can fool a resume into thinking broken work is done.

The fix has two halves: **(1)** expose the current usage % to automation, and
**(2)** a run strategy that checkpoints between small units and reschedules
itself across the reset. This wrapper is half (1); the strategy below is half (2).
It is **repo-agnostic** — drop the wrapper in any environment and any
project/session can follow the strategy.

---

## Why a wrapper (and not a hook)

Claude Code pipes a JSON blob to the **status line command** on every render,
and that blob is the **only** place `rate_limits` is exposed to automation:

```json
"rate_limits": {
  "five_hour": { "used_percentage": 94.2, "resets_at": 1738425600 },
  "seven_day": { "used_percentage": 41.0, "resets_at": 1738857600 }
}
```

There is **no hook** that fires on the "you're at 95% of your quota" popup, and
no env var / CLI command that returns the number. So the only way to get it into
a file that a governing loop can read is to **tee it from the status line**. The
wrapper captures it, then delegates rendering to the real `statusline.sh` so the
bar looks identical.

- `five_hour.used_percentage` is the **session limit** (the one that throws
  "You've hit your session limit · resets HH:MM").
- `resets_at` is a Unix epoch — exactly what you need to schedule the resume.
- Present only on **Pro/Max** plans, and only **after the first API response** in
  a session. Absent for API-key usage (sentinel just won't be written).

---

## Install

Point `~/.claude/settings.json` `statusLine` at the wrapper instead of the bar
directly. The wrapper calls the bar internally, so you lose nothing:

```jsonc
{
  "statusLine": {
    "type": "command",
    "command": "bash /home/<you>/.claude/statusline-governor.sh"
  }
}
```

Edit the `ORIG=...` path inside the wrapper if your `statusline.sh` lives
elsewhere. If the bar is missing, the wrapper falls back to a minimal render.

**Sentinel file** (written every render):

```
/tmp/claude-rate-limits.txt
five_hour_pct | five_hour_resets_at | seven_day_pct | seven_day_resets_at | written_epoch
e.g.  94.2|1738425600|41.0|1738857600|1738421000
```

`/tmp` is fine — it regenerates on the next render. If the file is missing or
stale (`written_epoch` old), treat usage as unknown and proceed cautiously
(one small unit, then re-check).

---

## The resilient-resume strategy (any repo)

The governor logic lives in **the main agent loop**, not inside a Workflow
script — a script can't read the sentinel or schedule a wakeup; the main loop
can do both. So structure long jobs as **small, sequentially-committed units**
and let the loop govern the cadence.

**Per unit of work:**
1. Do one small, well-specified change (or a small batch of disjoint-file changes).
2. Verify it (run its test / grep / syntax check).
3. **Commit it** with explicit file paths (`git add <paths>` — never `-A` if the
   tree has unrelated uncommitted work). One commit per unit = durable, attributable progress.
4. **Governor check** — read the sentinel:
   ```bash
   IFS='|' read -r five fr week wr ts < /tmp/claude-rate-limits.txt
   # if five >= 90  -> stop launching the next unit
   ```
5. If at/над threshold: stop, record progress in the plan doc, and schedule the
   resume for the reset:
   - `ScheduleWakeup(delaySeconds = fr - now + 60)` with a resume prompt that
     points at the plan doc.
   - On wake, the loop reads the plan, finds the last committed unit from
     `git log`, and continues from the next one.
6. Else: continue to the next unit.

**Make units idempotent / self-checking** ("if the helper already exists, skip")
so a re-run after a cap is safe even if a cached result is dirty.

### Why this beats "one big Workflow"
- A cap mid-run loses **one small unit**, not the whole run.
- Every completed unit is **committed**, so "what's done" is unambiguous from
  `git log` — independent of any workflow journal (which can mislead: a
  rate-limited agent records its *error* as a "result", so a naive
  `resumeFromRunId` skips it instead of redoing it).
- The plan doc + git history make the job **resumable from any session**
  (even a fresh `claude -r`), not just an in-memory workflow run.

### Cap-detection guard (if you DO use a Workflow script)
Detect the limit string and abort at a clean boundary instead of cascading:
```js
const r = await agent(prompt, opts)
if (typeof r === 'string' && /session limit|usage limit|weekly limit/i.test(r)) {
  log('usage cap hit — stopping at clean boundary'); return { paused: true }
}
// or THROW so the result isn't cached as success and resume re-runs it
```

### Caveats (don't oversell it)
- This **stops launching new** work; it can't freeze an in-flight agent call.
  Small units bound the in-flight loss.
- Threshold rides the **5h/7d rolling window**, i.e. the session/weekly cap —
  not a billing-credit balance (that isn't exposed at all).
- Riding *up to* 95% is inherently a little fragile (token accounting lags; one
  big call can overshoot). Prefer small budget-scaled batches **plus** this as
  the safety net.

---

## Worked example

A concrete plan doc (e.g. `docs/plans/<your-plan>.md`) using this pattern:
break the job into committed batches B0–Bn, put a governor check between each,
call `ScheduleWakeup` at `resets_at`, and make the plan resumable from `git log`
+ the doc after a `/compact` or a fresh session. The pattern exists *because*
ungoverned Workflow runs die on the 5-hour cap and lose in-flight work.
