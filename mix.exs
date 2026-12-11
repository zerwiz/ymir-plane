defmodule YmirPlane.MixProject do
  @moduledoc """
  The plane (Ymir's plan 392, plan 259 §15.16): one OTP umbrella.

    * `plane`  — the record: PostgreSQL, Oban, the home's registries, schedules, receipts, roles
    * `rooms`  — Bilskirnir's rooms, threads, runs, the scheduler and the API
    * `runner` — the seat runner: lanes, harnesses, the walls, the outbox (on every seat)
    * `arm`    — plan 392 step 1: the arm kept seated (phase 1b)
    * `canary` — every link of the fleet's road, proven every hour (moved in from Ymir with its history)
  """
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.2.0",
      start_permanent: Mix.env() == :prod,
      deps: [],
      releases: [
        ymir_plane: [
          applications: [
            plane: :permanent,
            rooms: :permanent,
            runner: :permanent,
            arm: :permanent
          ],
          include_executables_for: [:unix],
          strip_beams: true
        ]
      ]
    ]
  end
end
