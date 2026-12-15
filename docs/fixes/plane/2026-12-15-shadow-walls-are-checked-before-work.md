# A shadow room's walls are checked before it is given work

**What was wrong.** A shadow room could be scheduled or run now when `bwrap` could not build its walls; the
thread opened and only then failed as `shadow_unwalled`, so each slot left another open thread on Needs-you
instead of one room-level call to action (plan 446, P-0102).

**What changed.** `Plane.Threads.open_slot/4` checks `Plane.Shadow.wall_check()` before opening a thread for a
room whose shadow has mounts; when walls are unavailable it returns `{:error, {:shadow_unwalled, why}}` and
opens nothing. The API's run-now route reports that refusal as `409 shadow_unwalled`. `Plane.Web.Wire.needs/0`
adds one `shadow_unwalled` entry per such room, naming why the walls could not be built, so Needs-you shows the
room itself rather than repeated crashed runs. `Plane.Runs.execute/3` keeps its own check as defence in depth.

**Proof.** `mix test apps/rooms/test/plane/shadow_test.exs`.
