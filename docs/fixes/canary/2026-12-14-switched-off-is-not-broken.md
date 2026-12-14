# Fix: a link the operator switched off is "off", not "broken"

**Date:** 2026-12-14 · **Component:** canary

## What was wrong

The operator stopped a service at the desk, and the canary reported that link broken every hour.

## What changed

- A link that does not answer is read against the operator's switches: `<state>/desk-switches.json`, and the mark the
  desk's service door leaves on the heart (`~/.local/state/gimle/switched-off/<name>`, read over ssh from another seat).
  The mark is needed because the desk does not write the JSON file yet.
- A switched-off link is `off`: the run stays green and no alert is raised.
- Only honcho is mapped to a switch today.

## Proof

`cycle_test.exs`, the two "switched off" tests. The ssh road is a stand-in there.
