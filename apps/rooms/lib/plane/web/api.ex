defmodule Plane.Web.Api do
  @moduledoc "How rooms, threads, runs and events look on the wire. One shape for every window (plan 259 §15.5 row 21)."
  import Ecto.Query
  alias Plane.Repo
  alias Plane.Threads.Thread

  def room(r, extra \\ %{}) do
    d = r.definition || %{}

    Map.merge(
      %{
        id: r.id,
        title: r.title,
        kind: r.kind,
        project: r.project_id,
        seat: r.seat,
        schedule: d["schedule"],
        paused: r.paused,
        pause_reason: r.pause_reason,
        consecutive_failures: r.consecutive_failures,
        next_due_at: r.next_due_at,
        last_success_at: r.last_success_at,
        definition_hash: r.definition_hash,
        removed_at: r.removed_at
      },
      extra
    )
  end

  def room_detail(r) do
    d = r.definition || %{}

    room(r, %{
      definition:
        Map.take(
          d,
          ~w(command workdir lanes needs model harness writer timeout_s memory_max fresh_within_s retry_delays_s pause_after prompt_file prompt_sha256)
        ),
      open_threads:
        Repo.aggregate(from(t in Thread, where: t.room_id == ^r.id and t.state == "open"), :count)
    })
  end

  def thread(t) do
    %{
      id: t.id,
      room: t.room_id,
      parent: t.parent_id,
      title: t.title,
      state: t.state,
      reason: t.reason,
      verdict: t.verdict,
      trigger: t.trigger,
      scheduled_for: t.scheduled_for,
      missed: t.missed,
      project: t.project_id,
      seat: t.seat,
      created_at: t.inserted_at,
      updated_at: t.updated_at,
      archived_at: t.archived_at,
      dismissed_by: t.dismissed_by
    }
  end

  def run(r) do
    Map.take(r, [
      :id,
      :attempt,
      :lane,
      :harness,
      :model,
      :started_at,
      :ended_at,
      :exit_code,
      :outcome,
      :tokens_in,
      :tokens_out
    ])
  end

  def event(e), do: %{seq: e.seq, type: e.type, data: e.data, at: e.at, run: e.run_id}

  @doc "The lines the plane adds to /health: rooms, open threads, the newest thread's age, refused rooms."
  def health_extra do
    newest = Repo.one(from t in Thread, select: max(t.inserted_at))

    refused =
      try do
        Plane.Rooms.Loader.status().refused |> Enum.map(fn {id, why} -> %{id: id, why: why} end)
      catch
        :exit, _ -> []
      end

    %{
      rooms: Repo.aggregate(from(r in Plane.Rooms.Room, where: is_nil(r.removed_at)), :count),
      rooms_paused:
        Repo.aggregate(
          from(r in Plane.Rooms.Room, where: is_nil(r.removed_at) and r.paused),
          :count
        ),
      threads_open: Repo.aggregate(from(t in Thread, where: t.state == "open"), :count),
      threads_live:
        Repo.aggregate(from(t in Thread, where: t.state in ^Thread.active_states()), :count),
      newest_thread_at: newest,
      newest_thread_age_s: newest && DateTime.diff(DateTime.utc_now(), newest),
      rooms_refused: refused
    }
  rescue
    _ -> %{}
  end
end
