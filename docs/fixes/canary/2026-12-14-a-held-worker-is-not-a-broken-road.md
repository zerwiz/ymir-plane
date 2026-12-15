# Fix: a worker the governor holds is "off", not a broken road

**Date:** 2026-12-14 · **Component:** canary · **Plan:** 392 · **Problem:** P-0050

## What was wrong

On a machine with no headroom the governor refuses a new worker (`eindri-start` exit 3, "this machine holds new
workers"). The canary reported `dispatch (eindri-start) is broken` and raised a HIGH alert for the system working.

## What changed

- The dispatch link reads that refusal and reports `off`: the run stays green, no alert, and the later road links are
  skipped as "after the hold at dispatch".
- Any other refusal, including `herdr` refusing a seat with the same exit code, is still `broken`.

## Proof

`cycle_test.exs`, "a machine the governor holds is held, not broken": red before the change, green after. The governor
is a stand-in that prints the real door's words.
