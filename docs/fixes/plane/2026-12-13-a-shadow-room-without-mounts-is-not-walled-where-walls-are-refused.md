# A shadow room with no mounts no longer crashes where bwrap is refused

## What was wrong

A `command` room in shadow with no `mounts` needs no walls, so the wall check was skipped. Its empty mount list still
counted as "wrap the command in bwrap". On a seat where the system refuses bwrap, the run started and died with
`bwrap: setting up uid map: Permission denied`, exit 1.

## What changed

`apps/rooms/lib/plane/runs.ex`: a room with no mounts takes the read-only walls on a seat that can build them, and
runs plainly on a seat that cannot. A room with mounts is walled or opens as `shadow_unwalled`, as before.

## Proof

`MIX_ENV=test mix test apps/rooms/test/plane/shadow_test.exs`: the new test fails without the change and passes with it.
