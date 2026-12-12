defmodule Plane.Runner do
  @moduledoc """
  The seat runner (`bilskirnir-runner`, plan 259 §15.12): one per machine, from this same release. It claims the
  work placed on its seat, runs it here (pi first), and reports to the one plane.

  `PLANE_ROLE`: `plane` (the record only), `runner` (this seat's runner only, talking to `PLANE_URL` over the
  tailnet with `PLANE_RUNNER_TOKEN`), or `both` (the default: a plane with its own seat's runner, in one BEAM).
  """

  defdelegate role, to: Plane.Role
  def enabled?, do: Plane.Role.runner?()
  defdelegate seat, to: Plane.Role
  defdelegate executor, to: Plane.Role
  def slots, do: String.to_integer(System.get_env("PLANE_RUNNER_SLOTS", "2"))

  def link do
    Application.get_env(:plane, :runner_link) ||
      if(role() == :runner, do: Plane.Runner.Link.Http, else: Plane.Runner.Link.Local)
  end
end
