defmodule Plane.Runner do
  @moduledoc """
  The seat runner (`bilskirnir-runner`, plan 259 §15.12): one per machine, from this same release. It claims the
  work placed on its seat, runs it here (pi first), and reports to the one plane.

  `PLANE_ROLE`: `plane` (the record only), `runner` (this seat's runner only, talking to `PLANE_URL` over the
  tailnet with `PLANE_RUNNER_TOKEN`), or `both` (the default: a plane with its own seat's runner, in one BEAM).
  """

  def role do
    case Application.get_env(:ymir_plane, :role) || System.get_env("PLANE_ROLE") || "both" do
      r when r in ["plane", :plane] -> :plane
      r when r in ["runner", :runner] -> :runner
      _ -> :both
    end
  end

  def enabled?,
    do: role() in [:runner, :both] and Application.get_env(:ymir_plane, :runner_enabled, true)

  def seat, do: System.get_env("PLANE_SEAT") || Plane.Seats.self_name()
  def executor, do: "runner:" <> seat()
  def slots, do: String.to_integer(System.get_env("PLANE_RUNNER_SLOTS", "2"))

  def link do
    Application.get_env(:ymir_plane, :runner_link) ||
      if(role() == :runner, do: Plane.Runner.Link.Http, else: Plane.Runner.Link.Local)
  end
end
