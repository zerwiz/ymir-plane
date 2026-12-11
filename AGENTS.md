# AGENTS.md — working on the plane

The plane is Ymir's runtime for recurring agent work (rooms, threads, runs). Real rooms live in the operator's home;
this repository ships the engine and an example room.

## Before you change anything

- **This repository is public** (RULES/01). No secret, person, mailbox, client, host name, private address or home path,
  in any file, comment, fixture, commit message or author line.
- **Seat the hooks once:** `bin/gates/install-hooks.sh`. Every commit and push then meets `bin/gates/run-gates.sh`.
- **Never edit a file listed in `VENDORED`.** Those are Ymir's gates, copied byte for byte. Change them in Ymir, then
  run `bin/gates/vendor-sync.sh --update <ymir-commit>`.
- **A thread is open until proven** (RULES/02). Never add a road that archives a thread on an agent's word alone.

## How work leaves

- A branch and a pull request. Never a push to `main`; the pre-push hook refuses it.
- One fix note per change in `docs/fixes/<component>/`, and a test when behaviour changes.
- Stage named files only. No AI attribution anywhere.

## The commands

| Command | Does |
|---|---|
| `bin/gates/run-gates.sh staged` | The gates over what is staged (the pre-commit hook) |
| `bash tests/gates.test.sh` | Each gate refuses its planted fault, and a clean change passes |
| `bin/gates/vendor-sync.sh --check` | The borrowed gates still match Ymir |

## CHANGE LOG

- **2026-12-11** — written with the gates, before any code landed (Ymir's plan 259 §15, phase 0).
