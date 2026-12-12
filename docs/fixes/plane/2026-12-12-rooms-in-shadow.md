# Fix: a room can run in shadow beside the job it replaces, and never write its live record

**Date:** 2026-12-12 · **Component:** plane (rooms, runner) · **Plan:** 259 §9.2 and §12 phases 4–8; 392 step 2

## What was missing

The first rooms (the news room, the canary, the session digest, the daily briefing) must run for seven days beside
the loop or job that does the work today, without ever writing that job's record. The plane had no way to say so: a
room's prompt writes the live file, and the only guard was the agent's good manners. A `command` room was also
archived on exit 0 even when it named a writer whose proofs did not hold.

## What changed

- **`shadow:` in a room** (`Plane.Shadow`): `ends` (a date) and optional `mounts` (`live`, `shadow`, `seed`). With
  mounts, each shadow folder is mounted over its live folder inside the walls, so the room's unchanged paths land
  in the shadow. The seeds are copied from live before each run; what the last run left is kept in
  `<shadow>/.history/` (newest 50 per file).
- **Agent rooms** keep their walls and gain the mounts. **Command rooms** in shadow run in `bwrap` with the whole
  system read-only and only their shadow folders writable.
- **Never unwalled:** a seat that cannot build walls opens the thread as `shadow_unwalled` and starts nothing. "Can"
  is proven, not assumed: `bwrap` must answer a probe (kept ten minutes). Found on a heart running Ubuntu 24.04:
  bwrap is installed but refused (`setting up uid map: Permission denied`, AppArmor's restriction on unprivileged
  user namespaces), so a check for the executable alone would have started a shadow run and crashed it.
- **The `shadow_walls` proof:** holds only when the run was walled with every mount of its room. The loader refuses
  a shadow room whose writer names a record outside its shadow folders, or lacks this proof. An older plane does not
  know the proof and refuses the writer, so a room file written for shadow can never run live by accident.
- **`read:`** in an agent room: folders shown again, read-only, inside the walls (the home is hidden).
- **Command rooms with a writer** are proven by its proofs after exit 0, like agent rooms (`proof_failed` otherwise).
- `Plane.Runner.Proofs` moved to the `plane` app as `Plane.Proofs`, so the `rooms` app can use it.
- Every run in shadow writes a `shadow` event first ("SHADOW until …"; contract type `state.changed`); `/rooms`
  shows `shadow: {ends}`.

## Proof

- `mix test`: 119 tests, 0 failures. New: a shadow room loads and bad ones are refused by name; a writer on the
  live record, or without `shadow_walls`, refuses its room; no walls, or a bwrap that is installed but refused, opens
  `shadow_unwalled` and the live file is unchanged (command and agent); a command room in real `bwrap` reads its seed, writes "the live record" into the
  shadow, cannot write the real home, keeps the last result in `.history/` on the next run, and the live file stays
  byte for byte; an agent room in real `bwrap` does the same with `shadow_walls` holding; `read:` shows a hidden
  folder read-only; a command room whose writer's proof fails opens as `proof_failed`.
