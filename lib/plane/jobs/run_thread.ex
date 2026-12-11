defmodule Plane.Jobs.RunThread do
  @moduledoc """
  The Oban job behind every run. The `runs` queue's limit is the plane's cap on live runs (two, plan 259 §13.2).
  Retries are the plane's own (`Plane.Threads.finish_run/3`), so Oban never retries this job.
  """
  use Oban.Worker,
    queue: :runs,
    max_attempts: 1,
    unique: [
      period: :infinity,
      keys: [:thread_id, :attempt],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  require Logger
  alias Plane.{Rooms, Runs, Threads}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"thread_id" => id}}) do
    with %{} = t <- Threads.get(id) || {:cancel, "no thread #{id}"},
         %{} = room <-
           (t.room_id && Rooms.get(t.room_id)) || {:cancel, "thread #{id} has no room"},
         d = Rooms.definition(room),
         {:ok, t, run} <- Threads.start_run(id, %{lane: lane(d), harness: d.kind}) do
      result = Runs.execute(d, t, run)
      outcome = Threads.finish_run(run, result, d)
      Logger.info("plane: thread #{id} run #{run.attempt}: #{elem(outcome, 0)}")
      :ok
    else
      {:error, {:not_queued, state}} -> {:cancel, "thread #{id} is #{state}"}
      {:error, e} -> {:cancel, inspect(e)}
      {:cancel, _} = c -> c
    end
  end

  defp lane(%{kind: "command"}), do: "command"
  defp lane(%{lanes: [l | _]}), do: l
  defp lane(_), do: nil
end
