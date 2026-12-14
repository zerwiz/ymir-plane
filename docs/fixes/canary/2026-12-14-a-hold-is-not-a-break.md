# A governor hold is not a broken road

**2026-12-14.** When the machine held new workers, `eindri-start.sh` exited 3 and the canary reported "dispatch
(eindri-start) is broken", raising a HIGH alert for a system that was working.

## What changed

- `road.ex`: an exit 3 that says the machine holds new workers is a hold, not a failure.
- `cycle.ex`: the dispatch link and the road after it read `skipped`, with that reason; the round stays green and
  nothing is raised. Every other refusal is still a broken road.

## Proof

`apps/canary/test/cycle_test.exs`, "a machine that holds new workers is skipped, never broken" (fails on main).
