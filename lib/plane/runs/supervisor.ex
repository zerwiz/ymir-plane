defmodule Plane.Runs.Supervisor do
  @moduledoc "Holds the live runs. Each child is temporary: a crashed run is settled, never restarted blindly."
  use DynamicSupervisor

  def start_link(_), do: DynamicSupervisor.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok), do: DynamicSupervisor.init(strategy: :one_for_one)
end
