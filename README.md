# ymir-plane

The plane: a small Elixir/OTP runtime that runs a house's recurring agent work as **rooms**, and every firing of a room
as a **thread** that is archived only when its success is proven.

It is part of [Ymir](https://github.com/zerwiz/ymir). Its first tenant is **Bilskirnir's rooms**: scheduled agent
jobs, `command` jobs with no model, wakes, child threads, and a queue of turns per thread.

> [!NOTE]
> This repository was born with its gates. Read `AGENTS.md` and `RULES/` before your first change.

## The apps (one OTP umbrella, Ymir's plan 392)

| App | What it holds |
|---|---|
| `plane` | the record: PostgreSQL, Oban, the home's registries, schedules, receipts, roles |
| `rooms` | Bilskirnir's rooms, threads, runs, the scheduler and the loopback API |
| `runner` | the seat runner on every machine: lanes, harnesses, the walls, the outbox |
| `arm` | the arm kept seated (plan 392 step 1) |
| `canary` | every link of the fleet's road, proven every hour |

## What it is built on

| Block | Why |
|---|---|
| Elixir and OTP | supervision trees: a crashed run is noticed and named, never silently restarted |
| PostgreSQL | the record: rooms' runtime state, threads, runs and an append-only event log |
| Oban | durable jobs: a run handed to the queue survives a restart of the plane |
| Bandit and Plug | a small loopback HTTP API (`/health` first) |

## Licence

Apache 2.0, see `LICENSE`. It copies no other product's code; where it behaves like another tool, the behaviour was
read from that tool's public documentation and rewritten here.
