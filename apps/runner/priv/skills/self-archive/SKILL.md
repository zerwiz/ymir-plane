---
name: self-archive
description: End a plane run with its verdict. Use at the very end of a scheduled room's work, once, to say whether the job was done.
---

# Self-archive: end the run with its verdict

You are running inside a room of the plane. When your work is finished, say so **once**, as the last thing you do:

- If every step the prompt asked for succeeded (and its writer ran cleanly):

  ```sh
  bilskirnir-run done --summary "<one line: what you did>"
  ```

- If any step failed, or you could not finish:

  ```sh
  bilskirnir-run fail --reason "<one line: what failed>"
  ```

Saying `done` does not archive the thread by itself. The plane archives it only when your run ended cleanly and
every proof of the room's writer holds. If you say nothing, the thread stays open as `no_verdict`.

Never edit the room's record file directly; use the writer the prompt names.
