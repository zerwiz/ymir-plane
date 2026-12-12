defmodule Plane.Work do
  @moduledoc """
  The plane's side of the seat runners (plan 259 §15.12). The plane keeps the one record; a runner on each seat
  claims the work placed on its seat, runs it, and reports back through these functions — in the same BEAM
  (`Plane.Runner.Link.Local`) or over the tailnet (`Plane.Runner.Link.Http`). Every report carries a request id, so
  a runner that resends after a lost answer changes nothing twice.

  What a runner gets is a work order (a JSON map):

    * `"kind" => "room_run"` — one run of an agent room: its definition, its prompt text, its writer
    * `"kind" => "turn"` — one turn of a chat thread: the next queued message
  """
  import Ecto.Query
  alias Plane.{Repo, Rooms, Seats, Threads}
  alias Plane.Rooms.{Definition, Room}
  alias Plane.Threads.{Message, Run, Thread}

  def default_seat, do: System.get_env("PLANE_DEFAULT_SEAT") || Seats.self_name()

  # ── claiming ─────────────────────────────────────────────────────────────────────────────────

  @doc "Claim up to `n` pieces of work placed on `seat`. Each comes back as a work order with its run started."
  def claim(seat, n, executor) when is_binary(seat) and n > 0 do
    now = DateTime.utc_now()

    candidates =
      Repo.all(
        from t in Thread,
          left_join: r in Room,
          on: r.id == t.room_id,
          where: t.state == "queued" and t.seat == ^seat and not t.held,
          where: is_nil(t.not_before) or t.not_before <= ^now,
          where: is_nil(t.room_id) or r.kind == "agent",
          order_by: [asc: t.inserted_at],
          limit: ^n,
          select: t.id
      )

    candidates
    |> Enum.map(&claim_one(&1, executor))
    |> Enum.filter(& &1)
  end

  def claim(_, _, _), do: []

  defp claim_one(thread_id, executor) do
    Repo.transaction(fn ->
      t =
        Repo.one(
          from t in Thread,
            where: t.id == ^thread_id and t.state == "queued",
            lock: "FOR UPDATE SKIP LOCKED"
        )

      if is_nil(t), do: Repo.rollback(:taken)

      room = t.room_id && t.trigger != "chat" && Repo.get!(Room, t.room_id)

      # A room's thread that waits on him goes on as a turn when his answer is queued; otherwise it is a new run.
      if room && is_nil(next_message(t.id)) do
        d = Rooms.definition(room)
        {:ok, t, run} = start(t, %{executor: executor})

        %{
          "kind" => "room_run",
          "thread" => thread_map(t),
          "run" => %{"id" => run.id, "attempt" => run.attempt},
          "definition" => Definition.to_stored(d),
          "prompt" => Definition.prompt_text(d)
        }
      else
        case next_message(t.id) do
          nil ->
            t |> Ecto.Changeset.change(state: "waiting") |> Repo.update!()
            Repo.rollback(:nothing_queued)

          m ->
            m |> Ecto.Changeset.change(state: "sending") |> Repo.update!()
            {:ok, t, run} = start(t, %{executor: executor, message_id: m.id})

            %{
              "kind" => "turn",
              "thread" => thread_map(t),
              "run" => %{"id" => run.id, "attempt" => run.attempt},
              "message" => %{
                "id" => m.id,
                "text" => m.text,
                "pasted" => m.pasted,
                "by" => m.by,
                "from_thread" => m.from_thread,
                "attachments" => m.attachments
              },
              "definition" =>
                if(room,
                  do: Definition.to_stored(Rooms.definition(room)),
                  else: chat_definition(t)
                )
            }
        end
      end
    end)
    |> case do
      {:ok, order} -> order
      {:error, _} -> nil
    end
  end

  defp start(t, attrs) do
    # start_run takes its own lock; inside this transaction it is the same connection.
    Threads.start_run(t.id, Map.merge(attrs, %{heartbeat_at: DateTime.utc_now()}))
  end

  defp next_message(thread_id) do
    Repo.one(
      from m in Message,
        where: m.thread_id == ^thread_id and m.state == "queued",
        order_by: [desc: m.priority, asc: m.inserted_at, asc: m.id],
        limit: 1
    )
  end

  # What the run may do, decided here from the home's permissions file (plan 394); the runner enforces it.
  defp permission(t), do: Plane.Permissions.effective(t.project_id, t.mode)

  defp thread_map(t) do
    %{
      "id" => t.id,
      "room_id" => t.room_id,
      "parent_id" => t.parent_id,
      "project" => t.project_id,
      "seat" => t.seat,
      "model" => t.model,
      "lanes" => t.lanes,
      "lane" => t.lane,
      "permission" => permission(t),
      "secrets" => t.secrets || [],
      "scheduled_for" => t.scheduled_for && DateTime.to_iso8601(t.scheduled_for)
    }
  end

  # A chat thread is a conversation, not a room: its lanes, model and project are its own.
  defp chat_definition(t) do
    %Definition{
      id: "chat",
      kind: "agent",
      hash: "",
      title: t.title,
      project: t.project_id,
      lanes: if(t.lanes in [nil, []], do: ["pi"], else: t.lanes),
      model: t.model,
      skills: if(t.parent_id, do: ["self-archive"], else: []),
      timeout_s: 3600,
      memory_max: "1500M",
      retry_delays_s: [],
      pause_after: 1_000_000
    }
    |> Definition.to_stored()
  end

  # ── reports from a runner ────────────────────────────────────────────────────────────────────

  def event(thread_id, run_id, type, data, request_id) do
    result = Threads.event(thread_id, run_id, type, data, request_id)
    remember(thread_id, type, data || %{})
    result
  end

  # What a runner reports that the thread itself must carry: its worktree and branch, its PR, what it still owes.
  defp remember(thread_id, "run.prepared", %{"workspace" => %{"worktree" => wt, "branch" => b}})
       when is_binary(wt),
       do: set_thread(thread_id, worktree: wt, branch: b)

  defp remember(thread_id, "landed", %{"owed" => owed}), do: set_thread(thread_id, owed: owed)

  defp remember(thread_id, "landed", %{"pr_number" => n} = d),
    do: set_thread(thread_id, owed: nil, pr_number: n, pr_url: d["pr_url"], pr_repo: d["pr_repo"])

  defp remember(thread_id, "landed", _), do: set_thread(thread_id, owed: nil)
  defp remember(_thread_id, "steer.delivered", %{"message" => id}), do: Plane.Window.steered(id)
  defp remember(_, _, _), do: :ok

  defp set_thread(id, changes),
    # The reasons a runner may report, so a string from the road always meets a known atom.
    do: Repo.update_all(from(t in Thread, where: t.id == ^id), set: changes)

  @reasons ~w(crash timeout lane_limit lane_down agent_reported no_verdict proof_failed spawn_failed stopped interrupted asked plane_restart not_supported)a
  def reasons, do: @reasons

  @notable ~w(os_pid session_ref lane harness model tokens_in tokens_out)a

  def note(run_id, changes) do
    changes =
      [heartbeat_at: DateTime.utc_now()] ++
        for({k, v} <- changes, key = to_atom(k), key in @notable, do: {key, v})

    case Repo.get(Run, run_id) do
      nil -> {:error, :not_found}
      run -> {:ok, Threads.note_run(run, changes)}
    end
  end

  def heartbeat(run_ids, status \\ %{})

  def heartbeat(run_ids, status) when is_list(run_ids) do
    stops = stops_for(run_ids) ++ Plane.Window.steers_for(run_ids)

    status = Map.new(status || %{}, fn {k, v} -> {to_string(k), v} end)

    if status["seat"],
      do: Plane.SeatStatus.put(status["seat"], Map.put(status, "live_runs", length(run_ids)))

    Repo.update_all(from(r in Run, where: r.id in ^run_ids and is_nil(r.ended_at)),
      set: [heartbeat_at: DateTime.utc_now()]
    )

    stops
  end

  @doc "Runs the operator asked to stop or interrupt, for the runner that holds them: `[%{run_id, kind}]`."
  def stops_for([]), do: []

  def stops_for(run_ids) do
    Repo.all(
      from r in Run,
        where: r.id in ^run_ids and is_nil(r.ended_at) and not is_nil(r.stop_request),
        select: %{"run_id" => r.id, "kind" => r.stop_request}
    )
  end

  @doc "Do these runs all belong to this executor? (a seat reports only on its own runs)"
  def runs_of_executor?([], _), do: true

  def runs_of_executor?(ids, executor) do
    Repo.aggregate(from(r in Run, where: r.id in ^ids and r.executor != ^executor), :count) == 0
  end

  @doc "Settle a run a runner finished. A second finish of the same run changes nothing."
  def finish(run_id, result) do
    result = normalize(result)

    case Repo.get(Run, run_id) do
      nil ->
        {:error, :not_found}

      %Run{ended_at: e} when not is_nil(e) ->
        {:ok, :already}

      run ->
        t = Repo.get!(Thread, run.thread_id)

        if t.room_id && t.trigger != "chat" do
          d = Rooms.definition(Repo.get!(Room, t.room_id))
          {:ok, Threads.finish_run(run, result, d)}
        else
          {:ok, Threads.finish_turn(run, result)}
        end
    end
  end

  defp normalize(r) do
    r = Map.new(r, fn {k, v} -> {to_atom(k), v} end)

    r
    |> Map.update(:verdict, :failed, fn v ->
      if v in [:proven, "proven"], do: :proven, else: :failed
    end)
    |> Map.update(:reason, nil, fn
      nil -> nil
      a when is_atom(a) -> a
      s -> String.to_existing_atom(s)
    end)
  rescue
    ArgumentError -> Map.put(Map.new(r, fn {k, v} -> {to_atom(k), v} end), :reason, :crash)
  end

  defp to_atom(k) when is_atom(k), do: k
  defp to_atom(k) when is_binary(k), do: String.to_existing_atom(k)

  @doc "A runner that restarted names the runs it held: each is closed, its thread opened as plane_restart."
  def recover(run_ids) when is_list(run_ids) do
    for id <- run_ids, %Run{ended_at: nil} = run <- [Repo.get(Run, id)] do
      t = Repo.get!(Thread, run.thread_id)
      Threads.note_run(run, ended_at: DateTime.utc_now(), outcome: "plane_restart")

      Threads.event(t.id, run.id, "verdict", %{"verdict" => "failed", "reason" => "plane_restart"})

      if t.state == "running", do: Threads.open_for(t, "plane_restart")
      run.id
    end
  end
end
