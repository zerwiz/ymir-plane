# Fix: questions as buttons, plan approval and secret requests (plan 259 §15.11 rows 9, 10; §15.2 row 9)

**Date:** 2026-12-12 · **Component:** plane (rooms, runner) · **Plan:** 259 §15.4.4, track B's contract

## What was missing

Three of the contract's routes answered 409 "not built yet": answering a question, approving or rejecting a plan,
and saying a secret is set. An agent had no road to ask him anything.

## What changed

- **The agent's road** (`bilskirnir-run`): `ask "<question>" --option "<label>"…` (two to six whole actions),
  `plan <file | - | text>`, `secret <NAME> --file <the vault's .env file> --why "<line>"`; then it ends its turn. The run's
  preamble names the three.
- **The plane records each ask** (`asks` table): a question or a plan leaves the thread `waiting`; a secret request
  opens it as `needs_secret` and is a `secret_request` row in Needs you. A malformed ask opens the thread and says
  why.
- **His answer goes back as the thread's next turn**: the chosen option by its label; a plan approved (the thread's
  mode becomes `act`) or rejected, with his note; a secret only as "the name is now set". A room's thread now keeps
  its session too, so the turn after his answer continues the same conversation.
- **A secret's value never passes through the plane**: the route refuses a body carrying a `value`; the next run
  reads it by name from the vault (`bin/vault/hodd.sh get <file> <NAME>`, `PLANE_VAULT_DOOR` for a stand-in), sets it
  in the harness's environment, and masks it in every event before it leaves the seat. A room may also list
  `secrets: [{name, file}]` it always reads.
- Routes: `POST /threads/{id}/questions/{q}/answer`, `/plan/approve`, `/plan/reject`,
  `/secret-requests/{id}/fulfilled`. Thread detail carries `questions`, `plan`, `secret_requests` in the contract's
  shapes; the new event kinds travel as contract types.

## Proof

- `mix test`: 114 tests, 0 failures. New, against the stand-in harness and a stand-in vault: a question waits with
  two buttons, a wrong option is 400, his choice reaches the next turn and the thread is archived, a second answer is
  409; a plan approved sets `act` and the thread finishes, a rejected one carries his note; a secret request is a
  need, a body with a value is refused, a wrong name is refused, the right one lets the next run read the value, and
  the value is nowhere in the thread's events (`key is [masked]`); a one-option question opens with its reason.
