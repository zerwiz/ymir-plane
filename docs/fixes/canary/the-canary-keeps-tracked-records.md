# The canary keeps a record the home's git tracks

**Why.** After each run the canary removed that run's errand folder in the home. A sync had committed two runs' folders to the home,
so removing them left six tracked files missing on a seat (Rule 11).

**What.** The folder is removed only when the home's git tracks nothing in it.

**Proof.** `apps/canary/test/cycle_test.exs`, "a run record the home's git tracks is never removed".
