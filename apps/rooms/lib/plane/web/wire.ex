defmodule Plane.Web.Wire do
  @moduledoc "The contract's shapes (track B's `bilskirnir-plane-api.md`), built from the plane's records."
  import Ecto.Query
  alias Plane.{Repo, Threads}
  alias Plane.Rooms.Room
  alias Plane.Threads.{Event, Message, Run, Thread}

  # ── rooms ──

  def room(%Room{} = r) do
    d = r.definition || %{}
    counts = thread_counts(r.id)

    %{
      id: r.id,
      title: r.title,
      kind: r.kind,
      place: nil,
      project: r.project_id,
      schedule: schedule(d["schedule"]),
      paused: r.paused,
      pause_reason: r.paused && pause_code(r.pause_reason),
      next_due_at: r.next_due_at,
      last_success_at: r.last_success_at,
      fresh_within: d["fresh_within_s"],
      stale: stale?(r),
      consecutive_failures: r.consecutive_failures,
      open_threads: counts["open"] || 0,
      running_threads: (counts["running"] || 0) + (counts["queued"] || 0),
      lanes: d["lanes"] || [],
      writer: d["writer"],
      seat: r.seat,
      # A room in shadow runs beside the live job and never writes its record (plan 259 §9.2).
      shadow: d["shadow"] && %{ends: d["shadow"]["ends"]}
    }
  end

  def room_detail(%Room{} = r) do
    d = r.definition || %{}
    w = d["writer_def"]

    Map.merge(room(r), %{
      prompt: prompt_text(d),
      prompt_path: d["prompt_file"] && Path.join(["bilskirnir/rooms", r.id, d["prompt_file"]]),
      writer_detail:
        w &&
          %{
            id: w["id"],
            record: w["record"],
            proofs: Enum.flat_map(List.wrap(w["proof"]), &Map.keys/1)
          },
      timeout: d["timeout_s"],
      needs: d["needs"] || [],
      budget: %{
        memory_max: d["memory_max"],
        cpu_quota: d["cpu_quota"],
        timeout: d["timeout_s"],
        heavy: d["heavy"] == true
      },
      command: d["command"],
      model: d["model"]
    })
  end

  defp prompt_text(%{"dir" => dir, "prompt_file" => f}) when is_binary(dir) and is_binary(f) do
    case File.read(Path.join(dir, f)) do
      {:ok, t} -> t
      _ -> nil
    end
  end

  defp prompt_text(_), do: nil

  defp schedule(nil), do: nil

  defp schedule(%{"cron" => c, "timezone" => tz}),
    do: %{cron: c, timezone: tz, human: "on the cron #{c} (#{tz})"}

  # His switch is the truth: a room he paused is off; a room that paused itself names that.
  defp pause_code("operator"), do: "operator"
  defp pause_code("three_failures"), do: "three_failures"
  defp pause_code(nil), do: "operator"
  defp pause_code(other), do: if(other =~ "failed runs", do: "three_failures", else: "operator")

  def stale?(%Room{paused: true}), do: false

  def stale?(%Room{} = r) do
    case (r.definition || %{})["fresh_within_s"] do
      n when is_integer(n) ->
        since = r.last_success_at || r.inserted_at
        since != nil and DateTime.diff(DateTime.utc_now(), since) > n

      _ ->
        false
    end
  end

  defp thread_counts(room_id) do
    Repo.all(
      from t in Thread,
        where: t.room_id == ^room_id,
        group_by: t.state,
        select: {t.state, count(t.id)}
    )
    |> Map.new()
  end

  # ── threads ──

  def thread(%Thread{} = t) do
    runs =
      Repo.all(from r in Run, where: r.thread_id == ^t.id, order_by: [desc: r.attempt], limit: 1)

    last = List.first(runs)

    last_event =
      Repo.one(
        from e in Event,
          where: e.thread_id == ^t.id,
          order_by: [desc: e.seq],
          limit: 1,
          select: e.at
      )

    %{
      id: t.id,
      room_id: t.room_id,
      title: t.title,
      place: nil,
      project: t.project_id,
      state: t.state,
      reason: if(t.state == "open", do: t.reason),
      verdict: if(t.state == "open", do: verdict(t.verdict)),
      summary: if(t.state == "archived", do: t.verdict),
      trigger: t.trigger,
      scheduled_for: t.scheduled_for,
      started_at: last && last.started_at,
      ended_at: last && last.ended_at,
      updated_at: t.updated_at,
      later_succeeded: later_succeeded?(t),
      parent_id: t.parent_id,
      children: Repo.aggregate(from(c in Thread, where: c.parent_id == ^t.id), :count),
      seat: t.seat,
      branch: t.branch,
      pr: t.pr_number && %{number: t.pr_number, url: t.pr_url, repo: t.pr_repo},
      owed: t.owed,
      decision_id: t.decision_id,
      queued:
        Repo.aggregate(
          from(m in Message, where: m.thread_id == ^t.id and m.state == "queued"),
          :count
        ),
      purpose: t.purpose,
      progress: nil,
      pinned: t.pinned,
      hidden: t.hidden,
      activity: activity(t),
      active_at: last_event,
      model: t.model || (last && last.model),
      effort: t.effort,
      mode: t.mode
    }
  end

  def thread_detail(%Thread{} = t) do
    runs = Threads.runs(t.id)
    events = Threads.events(t.id)
    last_run = List.last(runs)

    proofs =
      for e <- events, e.type == "proof.result", last_run && e.run_id == last_run.id do
        %{name: e.data["name"], ok: e.data["ok"], detail: e.data["detail"]}
      end

    parent = t.parent_id && Threads.get(t.parent_id)

    Map.merge(thread(t), %{
      runs: Enum.map(runs, &run/1),
      proofs: proofs,
      events: Enum.map(events, &event/1),
      events_next: (List.last(events) || %{seq: 0}).seq,
      queue: Threads.messages(t.id, ["queued", "sending"]) |> Enum.map(&queued/1),
      wake: nil,
      secret_requests: Plane.Asks.for_thread(t.id, ["secret"]) |> Enum.map(&Plane.Asks.secret/1),
      questions: Plane.Asks.for_thread(t.id, ["question"]) |> Enum.map(&Plane.Asks.question/1),
      plan:
        Plane.Asks.for_thread(t.id, ["plan"]) |> List.last() |> then(&(&1 && Plane.Asks.plan(&1))),
      sign_ins: [],
      context: %{used: last_run && last_run.tokens_in, limit: nil, cost_usd: nil},
      tree: %{
        parent: parent && thread(parent),
        children: Enum.map(Threads.children(t.id), &thread/1)
      },
      models: [],
      actions: actions(t)
    })
  end

  def run(%Run{} = r) do
    %{
      id: "run_#{r.id}",
      attempt: r.attempt,
      lane: r.lane,
      harness: r.harness,
      model: r.model,
      seat: r.executor,
      started_at: r.started_at,
      ended_at: r.ended_at,
      exit_code: r.exit_code,
      tokens_in: r.tokens_in,
      tokens_out: r.tokens_out,
      context_used: nil,
      state: if(r.ended_at, do: "ended", else: "live"),
      outcome: r.outcome
    }
  end

  def queued(%Message{} = m),
    do: %{id: m.id, text: m.text, queued_at: m.inserted_at, by: m.by, state: m.state}

  # The contract's event types; the plane's finer kinds travel in data.kind.
  @wire %{
    "run.prepared" => "run.started",
    "agent.settled" => "agent.message",
    "agent.error" => "agent.message",
    "agent.retry" => "agent.message",
    "command.output" => "tool.result",
    "command.output_truncated" => "tool.result",
    "lane.refused" => "state.changed",
    "retry.scheduled" => "state.changed",
    "slot.missed" => "state.changed",
    "child.started" => "state.changed",
    "child.finished" => "state.changed",
    "landed" => "proof.result",
    "arm.lost" => "state.changed",
    "arm.seated" => "state.changed",
    "arm.back" => "state.changed",
    "decision.asked" => "state.changed",
    "decision.answered" => "operator.action",
    "lane.next" => "state.changed",
    "limit.wait" => "state.changed",
    "steer.delivered" => "user.message",
    "shadow" => "state.changed",
    "ask.question" => "state.changed",
    "ask.plan" => "state.changed",
    "ask.secret" => "secret.requested",
    "ask.answered" => "operator.action"
  }

  def event(%Event{} = e) do
    type = Map.get(@wire, e.type, e.type)
    data = e.data || %{}
    data = if e.type != type, do: Map.put(data, "kind", e.type), else: data
    data = Map.put_new_lazy(data, "summary", fn -> default_summary(e) end)

    data =
      if data["summary"] in [nil, ""],
        do: Map.put(data, "summary", default_summary(e)),
        else: data

    %{seq: e.seq, run_id: e.run_id && "run_#{e.run_id}", type: type, at: e.at, data: data}
  end

  defp default_summary(%Event{type: "run.started", data: d}), do: "run #{d["attempt"]} started"

  defp default_summary(%Event{type: "verdict", data: d}),
    do: "verdict: #{d["verdict"]}#{d["reason"] && " (#{d["reason"]})"}"

  defp default_summary(%Event{type: "state.changed", data: d}),
    do: "now #{d["state"]}#{d["reason"] && " (#{d["reason"]})"}"

  defp default_summary(%Event{type: "command.output", data: d}),
    do: (d["text"] || "") |> String.split("\n", trim: true) |> List.first("output")

  defp default_summary(%Event{type: t}), do: t

  defp verdict(nil),
    do: %{
      what: "The thread did not prove its work.",
      todo: "Read its steps, then retry or dismiss."
    }

  defp verdict(text) do
    case String.split(text, "\n", parts: 2) do
      [what, todo] -> %{what: what, todo: todo}
      [what] -> %{what: what, todo: "Read its steps, then retry or dismiss."}
    end
  end

  defp later_succeeded?(%Thread{state: "open", room_id: r, inserted_at: at}) when is_binary(r) do
    Repo.exists?(
      from x in Thread,
        where:
          x.room_id == ^r and x.state == "archived" and x.inserted_at > ^at and
            is_nil(x.dismissed_by)
    )
  end

  defp later_succeeded?(_), do: false

  defp activity(%Thread{state: s}) do
    case s do
      "running" -> "working"
      "queued" -> "working"
      "open" -> "needs_you"
      "waiting" -> "idle"
      "paused" -> "sleeping"
      _ -> "idle"
    end
  end

  defp actions(%Thread{} = t) do
    chat? = t.trigger == "chat"

    controls =
      case t.state do
        "running" -> ["stop", "interrupt", "pause"]
        s when s in ["queued", "waiting"] -> ["stop", "pause"]
        "paused" -> ["resume"]
        "open" -> if(t.reason == "stopped", do: ["resume"], else: [])
        _ -> []
      end

    base =
      case t.state do
        "open" ->
          if(Threads.system?(t),
            do: ["dismiss", "archive"],
            else: ["retry", "dismiss", "archive"]
          )

        "waiting" ->
          ["archive"]

        _ ->
          []
      end

    base ++
      controls ++
      if(chat? and t.state != "running",
        do: ["send", "set_model", "set_effort", "set_mode"],
        else: []
      ) ++
      [if(t.pinned, do: "unpin", else: "pin"), if(t.hidden, do: "unhide", else: "hide")]
  end

  def search(threads, q) when q in [nil, ""], do: threads

  def search(threads, q) do
    words = q |> String.downcase() |> String.split(~r/\s+/, trim: true)
    ids = Enum.map(threads, & &1.id)

    said =
      Repo.all(from m in Message, where: m.thread_id in ^ids, select: {m.thread_id, m.text})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    Enum.filter(threads, fn t ->
      hay =
        String.downcase(
          Enum.join(
            [t.title || "", t.purpose || "", t.verdict || "" | Map.get(said, t.id, [])],
            " "
          )
        )

      Enum.all?(words, &String.contains?(hay, &1))
    end)
  end

  # ── needs and projects ──

  def needs do
    rooms = Plane.Rooms.list()

    open =
      Repo.all(from t in Thread, where: t.state == "open", order_by: [asc: t.updated_at])
      |> Enum.map(fn t ->
        %{
          id: "need_" <> t.id,
          kind: "open_thread",
          thread_id: t.id,
          room_id: t.room_id,
          place: nil,
          sentence:
            "#{t.title || t.id} did not prove its work (#{t.reason}): " <> verdict(t.verdict).what,
          decision_id: t.decision_id,
          since: t.updated_at
        }
      end)

    unwalled =
      for r <- rooms,
          d = Plane.Rooms.definition(r),
          Plane.Shadow.walled?(d),
          {:error, why} <- [Plane.Shadow.wall_check()] do
        %{
          id: "need_shadow_unwalled_" <> r.id,
          kind: "shadow_unwalled",
          thread_id: nil,
          room_id: r.id,
          place: nil,
          sentence:
            "Room #{r.title} is in shadow and cannot be walled: #{why}. It will not run until bwrap works.",
          since: r.updated_at
        }
      end

    paused =
      for r <- rooms, r.paused, pause_code(r.pause_reason) == "three_failures" do
        %{
          id: "need_room_" <> r.id,
          kind: "paused_room",
          thread_id: nil,
          room_id: r.id,
          place: nil,
          sentence: "Room #{r.title} paused itself after three failed runs in a row.",
          since: r.updated_at
        }
      end

    stale =
      for r <- rooms, stale?(r) do
        %{
          id: "need_stale_" <> r.id,
          kind: "stale_room",
          thread_id: nil,
          room_id: r.id,
          place: nil,
          sentence: "Room #{r.title} has not proven a success inside its freshness window.",
          since: r.last_success_at || r.inserted_at
        }
      end

    secrets =
      for a <- Plane.Asks.waiting_secrets(), t = Threads.get(a.thread_id) do
        %{
          id: "need_" <> a.id,
          kind: "secret_request",
          thread_id: a.thread_id,
          room_id: t.room_id,
          place: nil,
          sentence: "#{t.title || a.thread_id} needs the secret #{a.name} (#{a.file}): #{a.why}",
          since: a.asked_at
        }
      end

    Enum.sort_by(open ++ unwalled ++ paused ++ stale ++ secrets, & &1.since, {:asc, DateTime})
  end

  def seats do
    said = Plane.SeatStatus.all()
    fleet = Plane.Seats.all()

    for name <- Enum.uniq(Map.keys(fleet) ++ Map.keys(said)) |> Enum.sort() do
      r = said[name] || %{}
      f = fleet[name] || %{}
      seen = r["seen_at"]
      fresh = seen && DateTime.diff(DateTime.utc_now(), seen) < 60

      %{
        name: name,
        roles: f[:roles] || [],
        registry_state: f[:state],
        runner:
          cond do
            is_nil(seen) -> "not_set"
            fresh -> "live"
            true -> "silent"
          end,
        seen_at: seen,
        busy: r["busy"],
        why: r["why"],
        free_mb: r["free_mb"],
        load_per_core: r["load_per_core"],
        live_runs: r["live_runs"]
      }
    end
  end

  def projects do
    rooms = Plane.Rooms.list()

    for {id, p} <- Plane.Projects.all() do
      mine = for r <- rooms, r.project_id == id, do: r.id

      open =
        Repo.aggregate(
          from(t in Thread, where: t.project_id == ^id and t.state == "open"),
          :count
        )

      %{id: id, name: p.name, place: nil, rooms: mine, open_threads: open}
    end
    |> Enum.sort_by(& &1.id)
  end
end
