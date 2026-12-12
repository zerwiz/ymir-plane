defmodule Plane.Runner.Application do
  @moduledoc "This seat's runner (plan 259 §15.12): its live runs, its outbox when the plane is elsewhere, and its loop."
  use Application
  alias Plane.Role

  @impl true
  def start(_type, _args) do
    children =
      if Role.runner?() do
        [
          {Registry, keys: :unique, name: Plane.Runner.Live},
          {Task.Supervisor, name: Plane.Runner.Tasks},
          {DynamicSupervisor, name: Plane.Runner.Runs, strategy: :one_for_one}
        ] ++
          if(Role.role() == :runner, do: [Plane.Runner.Outbox], else: []) ++
          if(Role.worker?(:runner_loop), do: [Plane.Runner.Loop], else: [])
      else
        []
      end

    Supervisor.start_link(children, strategy: :one_for_one, name: Plane.Runner.Supervisor)
  end
end
