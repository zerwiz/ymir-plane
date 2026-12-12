defmodule Plane.Runner.Link do
  @moduledoc """
  How a runner speaks to the plane. Two roads with one shape: `Local` (the same BEAM) and `Http` (the tailnet, with
  an outbox on disk). Reports (`event`, `note`, `finish`) carry request ids and may be repeated safely; `claim` is
  asked fresh each time and gives nothing when the plane cannot be reached.
  """
  @callback claim(seat :: String.t(), n :: pos_integer()) :: [map()]
  @callback event(
              thread_id :: String.t(),
              run_id :: integer(),
              type :: String.t(),
              data :: map(),
              request_id :: String.t()
            ) :: :ok
  @callback note(run_id :: integer(), changes :: map()) :: :ok
  @callback finish(run_id :: integer(), result :: map()) :: :ok
  @callback recover(run_ids :: [integer()]) :: :ok
  @callback heartbeat(run_ids :: [integer()], status :: map()) :: [map()]
end

defmodule Plane.Runner.Link.Local do
  @moduledoc "The runner in the plane's own BEAM. Orders go through JSON, so both roads hand the runner one shape."
  @behaviour Plane.Runner.Link

  @impl true
  def claim(seat, n),
    do: Plane.Work.claim(seat, n, Plane.Runner.executor()) |> Jason.encode!() |> Jason.decode!()

  @impl true
  def event(thread_id, run_id, type, data, request_id) do
    Plane.Work.event(thread_id, run_id, type, data, request_id)
    :ok
  end

  @impl true
  def note(run_id, changes), do: (Plane.Work.note(run_id, changes) && :ok) || :ok

  @impl true
  def finish(run_id, result) do
    Plane.Work.finish(run_id, result |> Jason.encode!() |> Jason.decode!())
    :ok
  end

  @impl true
  def recover(ids), do: (Plane.Work.recover(ids) && :ok) || :ok

  @impl true
  def heartbeat(ids, status \\ %{}), do: Plane.Work.heartbeat(ids, status)
end
