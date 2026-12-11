defmodule Plane.Boot do
  @moduledoc """
  Runs once at start, before Oban: anything recorded as live from before this boot is not live. Each such run is
  closed, its thread opened as `plane_restart`, its leftover process scope stopped, and any `runs` job Oban still
  holds as executing is cancelled so it does not start a second run behind the operator's back.
  """
  use GenServer, restart: :transient
  require Logger
  import Ecto.Query

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok)

  @impl true
  def init(:ok) do
    sweep()
    :ignore
  end

  def sweep do
    {runs, threads} = Plane.Threads.sweep_restart()
    for r <- runs, do: Plane.Runs.Process.stop(r.os_pid, r.session_ref)

    {n, _} =
      Plane.Repo.update_all(
        from(j in "oban_jobs", where: j.state == "executing" and j.queue == "runs"),
        set: [state: "cancelled", cancelled_at: DateTime.utc_now() |> DateTime.to_naive()]
      )

    if threads != [] or n > 0,
      do:
        Logger.warning(
          "plane: boot found #{length(threads)} thread(s) cut by a restart; opened as plane_restart"
        )

    %{runs: length(runs), threads: Enum.map(threads, & &1.id), jobs_cancelled: n}
  end
end
