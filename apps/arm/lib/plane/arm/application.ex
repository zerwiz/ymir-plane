defmodule Plane.Arm.Application do
  @moduledoc "The arm keeper runs where the plane runs, and only when `PLANE_ARM` is `watch` or `supervise`."
  use Application

  @impl true
  def start(_type, _args) do
    children =
      if Plane.Role.plane?() and Plane.Arm.mode() != :off and Plane.Role.worker?(:arm),
        do: [Plane.Arm.Keeper],
        else: []

    Supervisor.start_link(children, strategy: :one_for_one, name: Plane.Arm.Supervisor)
  end
end
