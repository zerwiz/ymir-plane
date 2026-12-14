# Fix: a restart waits for the hourly slot

**Date:** 2026-12-14 · **Component:** canary

## What was wrong

Every start ran a full round at once. One nightly update restarted the unit several times and seated a worker each time.

## What changed

The clock reads the time of `canary/latest.json`. A start runs at once only when that verdict is an hour old or more,
or there is none. Otherwise the round runs when the hour is up.

## Proof

`cycle_test.exs`, "a restart waits for the hourly slot".
