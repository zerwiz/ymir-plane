defmodule Plane.Threads do
  @moduledoc """
  The one place a thread changes state (RULES/02). A thread is archived only on a proven verdict; every other ending
  leaves it open with a named reason (plan 259 §7):

    `agent_reported` `no_verdict` `proof_failed` `crash` `timeout` `lane_limit` `lane_down` `plane_restart`
    `skipped_overlap` `not_supported` `shadow_unwalled`
  """
  import Ecto.Query
  alias Ecto.Multi
  alias Plane.Repo
  alias Plane.Rooms.{Definition, Room}
  alias Plane.Threads.{Event, Message, Run, Thread}

  @retryable ~w(crash timeout)

  def get(id), do: Repo.get(Thread, id)

  def list(filters \\ []) do
    Thread
    |> filter(filters)
    |> order_by([t], desc: t.inserted_at, desc: t.id)
    |> limit(^Keyword.get(filters, :limit, 200))
    |> Repo.all()
  end

  defp filter(q, []), do: q

  defp filter(q, [{:room, r} | rest]) when is_binary(r),
    do: q |> where([t], t.room_id == ^r) |> filter(rest)

  defp filter(q, [{:state, s} | rest]) when is_binary(s),
    do: q |> where([t], t.state == ^s) |> filter(rest)

  defp filter(q, [{:parent, p} | rest]) when is_binary(p),
    do: q |> where([t], t.parent_id == ^p) |> filter(rest)

  defp filter(q, [_ | rest]), do: filter(q, rest)

  def runs(thread_id),
    do: Repo.all(from r in Run, where: r.thread_id == ^thread_id, order_by: r.attempt)

  def events(thread_id, after_seq \\ 0) do
    Repo.all(
      from e in Event, where: e.thread_id == ^thread_id and e.seq > ^after_seq, order_by: e.seq
    )
  end

  def active?(room_id) do
    Repo.exists?(
      from t in Thread, where: t.room_id == ^room_id and t.state in ^Thread.active_states()
    )
  end

  # ── opening ──────────────────────────────────────────────────────────────────────────────────

  @doc """
  Open the thread for one slot of a room, with its job, in one transaction. A slot that already has a thread is
  refused by the unique index (`{:error, :slot_taken}`); a room whose last thread is still live gets a visible
  `skipped_overlap` thread instead of a run.
  """
  def open_slot(%Room{} = room, scheduled_for, trigger, missed \\ []) do
    case shadow_problem(room) do
      :ok -> do_open_slot(room, scheduled_for, trigger, missed)
      {:error, why} -> {:error, {:shadow_unwalled, why}}
    end
  end

  # A shadow room's walls are checked before it is given work; it is never opened unwalled.
  defp shadow_problem(room) do
    d = Definition.from_stored(room.definition || %{})

    if Plane.Shadow.walled?(d) do
      Plane.Shadow.wall_check()
    else
      :ok
    end
  end

  defp do_open_slot(room, scheduled_for, trigger, missed) do
    overlap? = active?(room.id)
    agent? = room.kind == "agent"

    thread = %Thread{
      id: Thread.new_id(),
      room_id: room.id,
      title: room.title,
      scheduled_for: scheduled_for,
      trigger: trigger,
      state: if(overlap?, do: "open", else: "queued"),
      reason: if(overlap?, do: "skipped_overlap"),
      verdict: if(overlap?, do: overlap_verdict()),
      missed: missed,
      definition_hash: room.definition_hash,
      project_id: room.project_id,
      seat: room.seat || Plane.Work.default_seat()
    }

    Multi.new()
    |> Multi.insert(:thread, thread,
      on_conflict: :nothing,
      conflict_target: [:room_id, :scheduled_for]
    )
    |> Multi.run(:job, fn _repo, %{thread: t} ->
      cond do
        is_nil(t.inserted_at) or t.state == "open" -> {:ok, nil}
        # An agent room's thread waits on its seat; that seat's runner claims it (Plane.Work).
        agent? -> {:ok, nil}
        true -> Oban.insert(Plane.Jobs.RunThread.new(%{thread_id: t.id, attempt: 1}))
      end
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{thread: %Thread{inserted_at: nil}}} ->
        {:error, :slot_taken}

      {:ok, %{thread: t}} ->
        # on_conflict: :nothing returns the struct even when nothing was written; read it back to be sure.
        case Repo.get(Thread, t.id) do
          nil ->
            {:error, :slot_taken}

          t ->
            if t.missed != [],
              do:
                event(t.id, nil, "slot.missed", %{
                  "missed" => Enum.map(t.missed, &DateTime.to_iso8601/1)
                })

            announce(t)
            if overlap?, do: {:skipped_overlap, t}, else: {:ok, t}
        end

      {:error, _, reason, _} ->
        {:error, reason}
    end
  end

  defp overlap_verdict,
    do:
      "Skipped: the room's earlier thread was still running at this slot.\nNothing to do unless it keeps happening; then lengthen the schedule."

  @doc "Run now: a manual thread, refused while the room has a live thread."
  def run_now(room_id, now \\ DateTime.utc_now()) do
    case Repo.get(Room, room_id) do
      nil -> {:error, :not_found}
      %Room{removed_at: r} when not is_nil(r) -> {:error, :removed}
      room -> if active?(room.id), do: {:error, :busy}, else: open_slot(room, now, "manual")
    end
  end

  # ── a run ────────────────────────────────────────────────────────────────────────────────────

  @doc "queued → running, with a new run. `{:error, state}` when the thread is not queued."
  def start_run(thread_id, attrs \\ %{}) do
    Repo.transaction(fn ->
      t = Repo.one(from t in Thread, where: t.id == ^thread_id, lock: "FOR UPDATE")

      cond do
        is_nil(t) -> Repo.rollback(:not_found)
        t.state != "queued" -> Repo.rollback({:not_queued, t.state})
        true -> :ok
      end

      attempt =
        (Repo.one(from r in Run, where: r.thread_id == ^t.id, select: max(r.attempt)) || 0) + 1

      now = DateTime.utc_now()

      run =
        Repo.insert!(
          struct(Run, Map.merge(%{thread_id: t.id, attempt: attempt, started_at: now}, attrs))
        )

      t = t |> Ecto.Changeset.change(state: "running", reason: nil) |> Repo.update!()
      {t, run}
    end)
    |> case do
      {:ok, {t, run}} ->
        event(t.id, run.id, "run.started", %{
          "attempt" => run.attempt,
          "lane" => run.lane,
          "harness" => run.harness
        })

        announce(t)
        {:ok, t, run}

      {:error, e} ->
        {:error, e}
    end
  end

  def note_run(%Run{} = run, changes), do: run |> Ecto.Changeset.change(changes) |> Repo.update!()

  @doc """
  Settle a run. `result` is `%{verdict: :proven | :failed, reason: atom_or_string, exit_code: int | nil,
  summary: String.t() | nil}`. Proven archives; a retryable failure with attempts left queues a new run after the
  room's delay; anything else opens the thread. Three failed runs in a row pause the room.
  """
  def finish_run(%Run{} = run, %{verdict: verdict} = result, %Definition{} = d) do
    now = DateTime.utc_now()
    reason = result[:reason] && to_string(result[:reason])

    run =
      note_run(run,
        ended_at: now,
        exit_code: result[:exit_code],
        outcome: if(verdict == :proven, do: "proven", else: reason)
      )

    t = Repo.get!(Thread, run.thread_id)

    event(t.id, run.id, "verdict", %{
      "verdict" => to_string(verdict),
      "reason" => reason,
      "exit_code" => result[:exit_code]
    })

    if verdict == :proven do
      t = archive!(t, result[:summary] || "Done.", now)
      room_success(t.room_id, now)
      {:archived, t}
    else
      # A provider's limit is not the room's failure: it costs a delay, never a run, and never pauses the room.
      failures =
        if reason in ["lane_limit", "stopped", "interrupted", "asked"],
          do: 0,
          else: room_failure(t.room_id)

      delays = d.retry_delays_s
      paused? = t.room_id != nil and failures >= d.pause_after

      cond do
        reason == "lane_limit" ->
          after_limit(t, run, result, d.lanes)

        reason in ["stopped", "interrupted"] ->
          {:open, open!(t, "stopped", verdict_text("stopped", result))}

        reason == "asked" ->
          after_ask(t, run, result)

        reason in @retryable and run.attempt <= length(delays) and not paused? ->
          delay = Enum.at(delays, run.attempt - 1)
          not_before = DateTime.add(DateTime.utc_now(), delay, :second)

          t =
            t
            |> Ecto.Changeset.change(
              state: "queued",
              reason: reason,
              not_before: if(d.kind == "agent", do: not_before)
            )
            |> Repo.update!()

          if d.kind != "agent" do
            {:ok, _} =
              Oban.insert(
                Plane.Jobs.RunThread.new(%{thread_id: t.id, attempt: run.attempt + 1},
                  schedule_in: delay
                )
              )
          end

          event(t.id, run.id, "retry.scheduled", %{"in_s" => delay, "attempt" => run.attempt + 1})
          announce(t)
          {:retrying, t, delay}

        true ->
          t = open!(t, reason, result[:verdict_text] || verdict_text(reason, result))
          if paused?, do: pause_room(t.room_id, failures)
          {:open, t}
      end
    end
  end

  # ── limits: retry at the limit, then lane fallback (plan 259 §15.4 C28, §15.5 row 10) ──

  defp after_limit(t, run, result, lanes) do
    lanes = if lanes in [nil, []], do: ["pi"], else: lanes

    streak =
      Repo.all(
        from r in Run, where: r.thread_id == ^t.id, order_by: [desc: r.attempt], select: r.outcome
      )
      |> Enum.take_while(&(&1 == "lane_limit"))
      |> length()

    kind = to_kind(result[:limit_kind])

    case Plane.Limits.plan(lanes, streak, t.limit_wait_s || 0, kind, result[:reset_s]) do
      {:next_lane, lane} ->
        t = requeue_after_limit(t, run, lane: lane, not_before: nil)

        event(t.id, run.id, "lane.next", %{
          "lane" => lane,
          "summary" => "at its limit on #{run.lane}; the next run takes #{lane}"
        })

        {:retrying, t, 0}

      {:wait, s, lane} ->
        until = DateTime.add(DateTime.utc_now(), s, :second)

        t =
          requeue_after_limit(t, run,
            lane: lane,
            not_before: until,
            limit_wait_s: (t.limit_wait_s || 0) + s
          )

        event(t.id, run.id, "limit.wait", %{
          "wait_s" => s,
          "until" => DateTime.to_iso8601(until),
          "summary" =>
            "every lane is at its limit; waiting #{div(s + 59, 60)} min, until #{Calendar.strftime(until, "%H:%M")} UTC"
        })

        {:retrying, t, s}

      {:give_up, why} ->
        {:open, open!(t, "lane_limit", verdict_text("lane_limit", %{detail: why}))}
    end
  end

  defp requeue_after_limit(t, run, changes) do
    # A chat turn's message goes back in the queue, first in line.
    if run.message_id,
      do:
        Repo.update_all(from(m in Message, where: m.id == ^run.message_id),
          set: [state: "queued"]
        )

    t =
      t
      |> Ecto.Changeset.change([state: "queued", reason: "lane_limit"] ++ changes)
      |> Repo.update!()

    announce(t)
    t
  end

  defp to_kind(k) when k in [:limit, :overload, :credit, :down], do: k

  defp to_kind(k) when k in ["limit", "overload", "credit", "down"],
    do: String.to_existing_atom(k)

  # ── what the agent asked him (plan 259 §15.11 rows 9, 10; §15.2 row 9) ──
  defp to_kind(_), do: :limit

  defp after_ask(t, run, result) do
    case Plane.Asks.record(t, run.id, result[:ask] || %{}) do
      {:ok, %{kind: "secret"} = a} ->
        {:open,
         open!(
           t,
           "needs_secret",
           verdict_text("needs_secret", %{detail: "#{a.name} in #{a.file}: #{a.why}"})
         )}

      {:ok, _} ->
        t =
          t
          |> Ecto.Changeset.change(state: "waiting", reason: nil, verdict: nil)
          |> Repo.update!()

        announce(t)
        {:waiting, t}

      {:error, why} ->
        {:open,
         open!(
           t,
           "agent_reported",
           verdict_text("agent_reported", %{detail: "it asked, but " <> why})
         )}
    end
  end

  # ── operator acts ────────────────────────────────────────────────────────────────────────────

  @doc "Retry an open thread: a new run in the same thread."
  def retry(thread_id, who \\ "operator") do
    with %Thread{state: "open"} = t <- get(thread_id) || {:error, :not_found},
         false <- system?(t) && :system,
         false <- t.room_id != nil and active_other?(t) do
      {:ok, t} = t |> Ecto.Changeset.change(state: "queued", not_before: nil) |> Repo.update()

      attempt =
        (Repo.one(from r in Run, where: r.thread_id == ^t.id, select: max(r.attempt)) || 0) + 1

      cond do
        t.trigger == "chat" or is_nil(t.room_id) ->
          # A chat thread retries its last message.
          last =
            Repo.one(
              from m in Message,
                where: m.thread_id == ^t.id and m.state == "sent",
                order_by: [desc: m.inserted_at],
                limit: 1
            )

          if last, do: queue_message(t.id, last.text, by: who, pasted: last.pasted)

        Plane.Rooms.get(t.room_id).kind == "agent" ->
          :ok

        true ->
          {:ok, _} = Oban.insert(Plane.Jobs.RunThread.new(%{thread_id: t.id, attempt: attempt}))
      end

      event(t.id, nil, "operator.action", %{"action" => "retry", "by" => who})
      Plane.Decisions.answer(t, "retry", who)
      announce(t)
      {:ok, t}
    else
      %Thread{state: s} -> {:error, {:not_open, s}}
      :system -> {:error, :system}
      true -> {:error, :busy}
      e -> e
    end
  end

  defp active_other?(t) do
    Repo.exists?(
      from x in Thread,
        where: x.room_id == ^t.room_id and x.id != ^t.id and x.state in ^Thread.active_states()
    )
  end

  @doc "Dismiss an open thread: archived, with who and when recorded. It is not a success."
  def dismiss(thread_id, who) when is_binary(who) and who != "" do
    case get(thread_id) do
      %Thread{state: "open"} = t ->
        now = DateTime.utc_now()

        {:ok, t} =
          t
          |> Ecto.Changeset.change(
            state: "archived",
            archived_at: now,
            dismissed_by: who,
            dismissed_at: now
          )
          |> Repo.update()

        event(t.id, nil, "operator.action", %{"action" => "dismiss", "by" => who})
        Plane.Decisions.answer(t, "dismiss", who)
        announce(t)
        {:ok, t}

      %Thread{state: s} ->
        {:error, {:not_open, s}}

      nil ->
        {:error, :not_found}
    end
  end

  # ── the plane's own restart ──────────────────────────────────────────────────────────────────

  @doc """
  At boot: every run recorded as live has no process any more. Close it, and open its thread as `plane_restart`
  (plan 259 §5.1). Returns the threads it opened. Their leftover process scopes are stopped by `Plane.Boot`.
  """
  def sweep_restart do
    now = DateTime.utc_now()
    local = local_executors()

    live =
      Repo.all(
        from r in Run, where: is_nil(r.ended_at) and (is_nil(r.executor) or r.executor in ^local)
      )

    for run <- live do
      note_run(run, ended_at: now, outcome: "plane_restart")

      event(run.thread_id, run.id, "verdict", %{
        "verdict" => "failed",
        "reason" => "plane_restart"
      })
    end

    ids = Enum.map(live, & &1.thread_id)
    threads = Repo.all(from t in Thread, where: t.state == "running" and t.id in ^ids)

    Enum.each(threads, &open!(&1, "plane_restart", verdict_text("plane_restart", %{})))

    {live, threads}
  end

  @doc "Runs this BEAM executes: the plane's own, and its local runner's when it has one."
  def local_executors do
    ["plane"] ++ if(Plane.Role.runner?(), do: [Plane.Role.executor()], else: [])
  end

  def open_for(%Thread{} = t, reason, detail \\ nil),
    do: open!(t, reason, verdict_text(reason, %{detail: detail}))

  # ── chat threads, the turn queue, children ───────────────────────────────────────────────────

  @doc """
  A new conversation thread (or a child, with `parent_id`), placed on a seat, with its first message queued.
  Its model must be in the catalogue.
  """
  def create_chat(attrs) do
    text = attrs[:text] || ""
    model = attrs[:model]
    parent = attrs[:parent_id]

    cond do
      String.trim(text) == "" ->
        {:error, :empty}

      parent && is_nil(get(parent)) ->
        {:error, {:no_parent, parent}}

      model && Plane.Ymir.model_listed?(model) != true ->
        {:error, {:model_refused, model}}

      true ->
        t =
          Repo.insert!(%Thread{
            id: Thread.new_id(),
            title:
              attrs[:title] ||
                text |> String.split("\n", trim: true) |> List.first("") |> String.slice(0, 80),
            trigger: "chat",
            state: "queued",
            parent_id: parent,
            project_id: attrs[:project],
            seat: attrs[:seat] || (parent && get(parent).seat) || Plane.Work.default_seat(),
            model: model,
            lanes: attrs[:lanes] || []
          })

        {:ok, _m} =
          queue_message(t.id, text,
            by: attrs[:by],
            pasted: attrs[:pasted] || [],
            request_id: attrs[:request_id]
          )

        if parent,
          do:
            event(parent, nil, "child.started", %{
              "child" => t.id,
              "summary" => "started child #{t.id}: #{t.title}"
            })

        announce(t)
        {:ok, get(t.id)}
    end
  end

  @doc "Queue a message. A thread that is idle or open takes it up again; a room's thread does not take messages."
  def queue_message(thread_id, text, opts \\ []) do
    t = get(thread_id)

    cond do
      is_nil(t) ->
        {:error, :not_found}

      # A room's thread takes a message only when it waits on him (an answer, an approval, a secret set).
      t.room_id != nil and t.trigger != "chat" and
          not (opts[:force] == true and t.state in ["waiting", "open"]) ->
        {:error, :not_now}

      system?(t) ->
        {:error, :not_now}

      true ->
        m =
          Repo.insert!(%Message{
            id: Message.new_id(),
            thread_id: t.id,
            text: text,
            pasted: opts[:pasted] || [],
            attachments: opts[:attachments] || [],
            mode: opts[:mode] || "queue",
            by: opts[:by],
            from_thread: opts[:from_thread],
            request_id: opts[:request_id]
          })

        if t.state in ["waiting", "open", "archived", "paused"] do
          t
          |> Ecto.Changeset.change(
            state: "queued",
            reason: nil,
            verdict: nil,
            archived_at: nil,
            held: false
          )
          |> Repo.update!()
        end

        event(t.id, nil, "user.message", %{
          "message" => m.id,
          "by" => m.by,
          "summary" => String.slice(text, 0, 160)
        })

        announce(get(t.id))
        {:ok, m}
    end
  end

  def messages(thread_id, states \\ nil) do
    q = from m in Message, where: m.thread_id == ^thread_id, order_by: [asc: m.inserted_at]
    q = if states, do: where(q, [m], m.state in ^states), else: q
    Repo.all(q)
  end

  def edit_message(thread_id, id, text), do: change_queued(thread_id, id, text: text)
  def cancel_message(thread_id, id), do: change_queued(thread_id, id, state: "cancelled")

  defp change_queued(thread_id, id, changes) do
    case Repo.get(Message, id) do
      %Message{thread_id: ^thread_id, state: "queued"} = m ->
        {:ok, m |> Ecto.Changeset.change(changes) |> Repo.update!()}

      %Message{thread_id: ^thread_id} ->
        {:error, :not_now}

      _ ->
        {:error, :not_found}
    end
  end

  @doc """
  Settle one turn of a chat thread. The agent said `done` (and its proofs hold): the thread is archived. It said
  `fail`, or the turn crashed: the thread opens with the reason. It said nothing: the turn simply ended, and the
  thread waits for its next message. A child that ends wakes its parent.
  """
  def finish_turn(%Run{} = run, result) do
    now = DateTime.utc_now()
    reason = result[:reason] && to_string(result[:reason])

    run =
      note_run(run,
        ended_at: now,
        exit_code: result[:exit_code],
        outcome: if(result[:verdict] == :proven, do: "proven", else: reason)
      )

    if run.message_id do
      Repo.update_all(from(m in Message, where: m.id == ^run.message_id),
        set: [state: "sent", sent_at: now]
      )
    end

    t = Repo.get!(Thread, run.thread_id)

    # A conversation's turn that simply ended is not a failure; say so on the record.
    word =
      if reason == "no_verdict" and is_nil(t.parent_id),
        do: "turn_ended",
        else: to_string(result[:verdict])

    event(t.id, run.id, "verdict", %{
      "verdict" => word,
      "reason" => if(word == "turn_ended", do: nil, else: reason),
      "summary" =>
        if(word == "turn_ended", do: "the turn ended", else: "verdict: #{word} (#{reason})")
    })

    t =
      cond do
        reason == "stopped" ->
          open!(t, "stopped", verdict_text("stopped", result))

        reason == "asked" ->
          elem(after_ask(t, run, result), 1)

        reason == "interrupted" ->
          t =
            t
            |> Ecto.Changeset.change(
              state: if(t.held, do: "paused", else: "waiting"),
              reason: nil
            )
            |> Repo.update!()

          announce(t)
          t

        reason == "lane_limit" ->
          lanes = if t.lanes in [nil, []], do: ["pi"], else: t.lanes

          case after_limit(t, run, result, lanes) do
            {:retrying, t, _} -> t
            {:open, t} -> t
          end

        result[:verdict] == :proven ->
          archive!(t, result[:summary] || "Done.", now)

        # A child was given a task: ending without a word is not idle, it is unproven, and its parent must hear.
        reason == "no_verdict" and t.parent_id != nil ->
          open!(t, reason, verdict_text(reason, result))

        reason == "no_verdict" ->
          more? =
            Repo.exists?(from m in Message, where: m.thread_id == ^t.id and m.state == "queued")

          next =
            cond do
              t.held -> "paused"
              more? -> "queued"
              true -> "waiting"
            end

          t = t |> Ecto.Changeset.change(state: next) |> Repo.update!()

          announce(t)
          t

        true ->
          open!(t, reason, result[:verdict_text] || verdict_text(reason, result))
      end

    if t.state in ["archived", "open"] and t.parent_id, do: wake_parent(t)
    {String.to_atom(t.state), t}
  end

  @doc "A child ended: the parent gets one message saying so, and wakes if it was idle (plan 259 §15.2 row 4)."
  def wake_parent(%Thread{parent_id: pid} = child) when is_binary(pid) do
    line =
      case child.state do
        "archived" ->
          "Child thread @#{child.id} (#{child.title}) finished: #{child.verdict}"

        _ ->
          "Child thread @#{child.id} (#{child.title}) stopped without proof (#{child.reason}): #{child.verdict}"
      end

    event(pid, nil, "child.finished", %{
      "child" => child.id,
      "state" => child.state,
      "reason" => child.reason,
      "summary" => line
    })

    queue_message(pid, "[from the plane] " <> line, by: "plane", from_thread: child.id)
  end

  def wake_parent(_), do: :ok

  @doc """
  A thread the plane itself writes (the arm keeper, plan 392 step 1): no room, no run, its own `trigger`. It is born
  `open` with its reason, or `archived` with what happened. It takes no messages and no retry: its keeper acts.
  """
  def record_system(%{trigger: trigger, title: title, state: state} = a)
      when state in ["open", "archived"] do
    now = DateTime.utc_now()

    t =
      Repo.insert!(%Thread{
        id: Thread.new_id(),
        title: title,
        trigger: trigger,
        state: state,
        reason: a[:reason],
        verdict: a[:verdict],
        seat: a[:seat] || Plane.Role.seat(),
        archived_at: if(state == "archived", do: now)
      })

    for {type, data} <- a[:events] || [], do: event(t.id, nil, type, data)
    event(t.id, nil, "state.changed", %{"state" => state, "reason" => a[:reason]})
    announce(t)
    {:ok, t}
  end

  def system?(%Thread{room_id: nil, trigger: tr}), do: tr not in ["chat"]
  def system?(_), do: false

  # ── the handles on the queue (plan 259 §15.4 C13, §15.11 row 7) ──

  @doc """
  Stop (`:stop`) or interrupt (`:interrupt`) a thread. A live run is asked to end through its runner's heartbeat;
  stop opens the thread as `stopped` (its history kept, the queue held); interrupt ends the turn and waits for the
  next message. A thread not yet started is settled at once.
  """
  def stop(thread_id, kind, who) when kind in [:stop, :interrupt] do
    case get(thread_id) do
      nil ->
        {:error, :not_found}

      %Thread{state: "running"} = t ->
        {n, _} =
          Repo.update_all(from(r in Run, where: r.thread_id == ^t.id and is_nil(r.ended_at)),
            set: [stop_request: to_string(kind)]
          )

        event(t.id, nil, "operator.action", %{
          "action" => to_string(kind),
          "by" => who,
          "summary" => "#{kind} asked by #{who}"
        })

        if n > 0, do: {:ok, t}, else: {:error, :not_now}

      %Thread{state: s} = t when s in ["queued", "waiting"] ->
        event(t.id, nil, "operator.action", %{
          "action" => to_string(kind),
          "by" => who,
          "summary" => "#{kind} by #{who}"
        })

        t =
          if kind == :stop,
            do: open!(t, "stopped", verdict_text("stopped", %{})),
            else: t |> Ecto.Changeset.change(state: "waiting") |> Repo.update!()

        announce(t)
        {:ok, t}

      _ ->
        {:error, :not_now}
    end
  end

  @doc "Hold a thread after its current turn (pause)."
  def hold(thread_id, who) do
    case get(thread_id) do
      %Thread{state: s} = t when s in ["queued", "waiting", "running"] ->
        state = if s == "running", do: s, else: "paused"
        t = t |> Ecto.Changeset.change(held: true, state: state) |> Repo.update!()

        event(t.id, nil, "operator.action", %{
          "action" => "pause",
          "by" => who,
          "summary" => "paused by #{who}"
        })

        announce(t)
        {:ok, t}

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_now}
    end
  end

  @doc "Let a paused or stopped thread go on (resume)."
  def resume(thread_id, who) do
    case get(thread_id) do
      %Thread{} = t
      when t.state == "paused" or (t.state == "open" and t.reason == "stopped") or t.held ->
        more? =
          Repo.exists?(from m in Message, where: m.thread_id == ^t.id and m.state == "queued")

        room? = t.room_id != nil and t.trigger != "chat"

        next =
          cond do
            t.state == "running" -> "running"
            more? or room? -> "queued"
            true -> "waiting"
          end

        t =
          t
          |> Ecto.Changeset.change(held: false, state: next, reason: nil, verdict: nil)
          |> Repo.update!()

        if next == "queued" and room? and Plane.Rooms.get(t.room_id).kind != "agent" do
          attempt =
            (Repo.one(from r in Run, where: r.thread_id == ^t.id, select: max(r.attempt)) || 0) +
              1

          {:ok, _} = Oban.insert(Plane.Jobs.RunThread.new(%{thread_id: t.id, attempt: attempt}))
        end

        event(t.id, nil, "operator.action", %{
          "action" => "resume",
          "by" => who,
          "summary" => "resumed by #{who}"
        })

        announce(t)
        {:ok, t}

      nil ->
        {:error, :not_found}

      _ ->
        {:error, :not_now}
    end
  end

  @doc "Send a queued message now: it goes to the front of the queue."
  def send_now(thread_id, id) do
    case Repo.get(Message, id) do
      %Message{thread_id: ^thread_id, state: "queued"} = m ->
        top =
          Repo.one(from x in Message, where: x.thread_id == ^thread_id, select: max(x.priority)) ||
            0

        {:ok, m |> Ecto.Changeset.change(priority: top + 1) |> Repo.update!()}

      %Message{thread_id: ^thread_id} ->
        {:error, :not_now}

      _ ->
        {:error, :not_found}
    end
  end

  def set_flag(thread_id, field, value) when field in [:pinned, :hidden] do
    case get(thread_id) do
      nil -> {:error, :not_found}
      t -> {:ok, t |> Ecto.Changeset.change([{field, value}]) |> Repo.update!()}
    end
  end

  @doc "The next turn's model, effort or mode. A model the catalogue does not list is refused."
  def settings(thread_id, %{} = s) do
    t = get(thread_id)

    cond do
      is_nil(t) ->
        {:error, :not_found}

      s["model"] && Plane.Ymir.model_listed?(s["model"]) != true ->
        {:error, {:model_refused, s["model"]}}

      s["effort"] && s["effort"] not in ~w(low medium high) ->
        {:error, :bad}

      s["mode"] && s["mode"] not in ~w(ask plan act) ->
        {:error, :bad}

      true ->
        {:ok,
         t
         |> Ecto.Changeset.change(
           Enum.reject(
             [model: s["model"], effort: s["effort"], mode: s["mode"]],
             &is_nil(elem(&1, 1))
           )
         )
         |> Repo.update!()}
    end
  end

  def children(thread_id),
    do: Repo.all(from t in Thread, where: t.parent_id == ^thread_id, order_by: t.inserted_at)

  # ── events ───────────────────────────────────────────────────────────────────────────────────

  @doc "Append one event. With a request id, a resend of the same event is a no-op that returns the first one."
  def event(thread_id, run_id, type, data, request_id \\ nil) do
    data = Plane.Mask.deep(data || %{})

    if request_id do
      case Repo.one(
             from e in Event, where: e.thread_id == ^thread_id and e.request_id == ^request_id
           ) do
        nil -> insert_event(thread_id, run_id, type, data, request_id)
        e -> {:ok, e}
      end
    else
      insert_event(thread_id, run_id, type, data, nil)
    end
  end

  defp insert_event(thread_id, run_id, type, data, request_id) do
    Repo.transaction(fn ->
      {1, [seq]} =
        Repo.update_all(from(t in Thread, where: t.id == ^thread_id, select: t.event_seq),
          inc: [event_seq: 1]
        )

      Repo.insert!(%Event{
        thread_id: thread_id,
        run_id: run_id,
        seq: seq,
        type: type,
        data: data,
        request_id: request_id,
        at: DateTime.utc_now()
      })
    end)
  end

  # ── helpers ──────────────────────────────────────────────────────────────────────────────────

  defp archive!(t, summary, now) do
    t =
      t
      |> Ecto.Changeset.change(
        state: "archived",
        reason: nil,
        verdict: summary,
        archived_at: now,
        lane: nil,
        limit_wait_s: 0
      )
      |> Repo.update!()

    event(t.id, nil, "state.changed", %{"state" => "archived"})
    announce(t)
    t
  end

  defp open!(t, reason, verdict) do
    t =
      t
      |> Ecto.Changeset.change(state: "open", reason: reason, verdict: verdict)
      |> Repo.update!()

    event(t.id, nil, "state.changed", %{"state" => "open", "reason" => reason})
    announce(t)

    # Needs you is the decisions ledger: asked once (plan 388).
    case Plane.Decisions.ask(t) do
      id when is_binary(id) -> %{t | decision_id: id}
      _ -> t
    end
  end

  defp room_success(nil, _), do: :ok

  defp room_success(room_id, now) do
    Repo.update_all(from(r in Room, where: r.id == ^room_id),
      set: [consecutive_failures: 0, last_success_at: now]
    )
  end

  defp room_failure(nil), do: 0

  defp room_failure(room_id) do
    {1, [n]} =
      Repo.update_all(from(r in Room, where: r.id == ^room_id, select: r.consecutive_failures),
        inc: [consecutive_failures: 1]
      )

    n
  end

  defp pause_room(room_id, n) do
    _ = n
    Plane.Rooms.pause(room_id, "three_failures")
  end

  @doc "The two lines an open thread shows: what failed, and what to do."
  def verdict_text(reason, result) do
    code = result[:exit_code]
    detail = result[:detail]

    case reason do
      "crash" ->
        "The run exited with code #{code}#{detail && ": " <> detail}.\nRead its output below, fix the cause, then retry."

      "timeout" ->
        "The run passed the room's time limit and was stopped.\nRaise the limit or make the job faster, then retry."

      "plane_restart" ->
        "The plane stopped while this run was live.\nRetry it; nothing else is needed."

      "no_verdict" ->
        "The run ended without saying done or failed.\nRead its steps, then retry or dismiss."

      "proof_failed" ->
        "The run said done, but a proof does not hold#{detail && ": " <> detail}.\nRead the failed proof, fix the writer or the run, then retry."

      "agent_reported" ->
        "The agent reported a failure#{detail && ": " <> detail}.\nRead its reason, then retry or dismiss."

      "not_supported" ->
        "This room's kind cannot run on this plane yet#{detail && ": " <> detail}.\nDismiss it, or pause the room until the lane exists."

      "needs_secret" ->
        "The run needs a secret#{detail && ": " <> detail}.\nSet it by name through the desk's secrets form; the thread goes on by itself."

      "stopped" ->
        "You stopped this run; its history is kept.\nSend a message or resume it to go on."

      "lane_limit" ->
        "Every lane this room may use is at its provider's limit#{detail && ": " <> detail}.\nIt retries by itself; if it stays open, add a second lane to the room."

      "lane_down" ->
        "No lane could take this run#{detail && ": " <> detail}.\nCheck the room's lanes and model against the catalogue, then retry."

      "shadow_unwalled" ->
        "This room is in shadow and its walls could not be built#{detail && ": " <> detail}.\nInstall bwrap on its seat (a shadow run never runs unwalled), then retry."

      "spawn_failed" ->
        "The run could not be started#{detail && ": " <> detail}.\nCheck the room's command and folder, then retry."

      other ->
        "The run failed (#{other}).\nRead its steps, then retry or dismiss."
    end
  end

  defp announce(%Thread{} = t) do
    Phoenix.PubSub.broadcast(Plane.PubSub, "threads", {:thread, t.id, t.state})

    if t.room_id,
      do: Phoenix.PubSub.broadcast(Plane.PubSub, "room:" <> t.room_id, {:thread, t.id, t.state})

    :ok
  end
end
