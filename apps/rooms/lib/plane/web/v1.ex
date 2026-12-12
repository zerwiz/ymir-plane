defmodule Plane.Web.V1 do
  @moduledoc """
  The plane's API, version 1: the contract Gimlé's rooms surface reads (track B,
  `docs/reference/bilskirnir-plane-api.md` in the Gimlé repository). Mounted at `/api/v1`.

  Every answer is JSON. An error is `{"ok": false, "error": {"code", "message"}}`. Every write is a POST that may
  carry `request_id`: the same id twice returns the same receipt and does the thing once. `X-Bilskirnir-Actor` names
  who acted. When `PLANE_API_TOKEN` is set, every route needs `Authorization: Bearer <token>`; the runner routes take
  `PLANE_RUNNER_TOKEN` too.
  """
  use Plug.Router
  alias Plane.{Receipts, Repo, Rooms, Threads, Work}
  alias Plane.Threads.Thread
  alias Plane.Web.Wire

  plug :match

  # Attachments are at most 5 MB together (about 6.7 MB as base64); the parser allows a margin, the plane says no in words.
  plug Plug.Parsers,
    parsers: [:json],
    json_decoder: Jason,
    pass: ["application/json"],
    length: 12_000_000

  plug :auth
  plug :dispatch

  # ── reads ──────────────────────────────────────────────────────────────────────────────────────

  get "/rooms" do
    ok(conn, %{rooms: Enum.map(Rooms.list(), &Wire.room/1)})
  end

  get "/rooms/:id" do
    case Rooms.get(id) do
      nil ->
        err(conn, 404, "not_found", "There is no room named #{id}.")

      r ->
        ok(conn, %{
          room: Wire.room_detail(r),
          threads: Enum.map(Threads.list(room: id, limit: 50), &Wire.thread/1)
        })
    end
  end

  get "/rooms/:id/audit" do
    with {:ok, from, _} <- DateTime.from_iso8601(conn.query_params["from"] || ""),
         {:ok, to, _} <- DateTime.from_iso8601(conn.query_params["to"] || ""),
         {:ok, r} <- Plane.Audit.slots(id, from, to) do
      ok(conn, r)
    else
      {:error, :not_found} -> err(conn, 404, "not_found", "There is no room named #{id}.")
      {:error, :no_schedule} -> err(conn, 409, "not_now", "Room #{id} has no schedule to audit.")
      _ -> err(conn, 400, "bad_request", "An audit needs from and to as ISO 8601 times.")
    end
  end

  get "/threads" do
    p = conn.query_params
    hidden? = p["hidden"] in ["1", "true"]

    threads =
      Threads.list(room: p["room"], state: p["state"], parent: p["parent"], limit: 500)
      |> Enum.filter(&(hidden? or not &1.hidden))
      |> Wire.search(p["q"])

    ok(conn, %{threads: Enum.map(threads, &Wire.thread/1)})
  end

  get "/threads/:id" do
    case Threads.get(id) do
      nil -> err(conn, 404, "not_found", "There is no thread #{id}.")
      t -> ok(conn, %{thread: Wire.thread_detail(t)})
    end
  end

  get "/threads/:id/events" do
    after_seq = int(conn.query_params["after"], 0)

    case Threads.get(id) do
      nil ->
        err(conn, 404, "not_found", "There is no thread #{id}.")

      _ ->
        events = Threads.events(id, after_seq)

        ok(conn, %{
          events: Enum.map(events, &Wire.event/1),
          next: (List.last(events) || %{seq: after_seq}).seq
        })
    end
  end

  # The right sidebar (plan 259 §15.10). A panel the plane cannot fill yet says so, by name.
  for panel <- ~w(files file changes terminal pr screen preview) do
    get "/threads/:id/#{panel}" do
      Plane.Web.Panels.answer(conn, id, unquote(panel))
    end
  end

  get "/threads/:id/commands" do
    case Threads.get(id) do
      nil -> err(conn, 404, "not_found", "There is no thread #{id}.")
      t -> ok(conn, %{commands: Plane.Window.commands(t, Wire.thread_detail(t).actions)})
    end
  end

  get "/needs" do
    ok(conn, %{needs: Wire.needs()})
  end

  # Every seat of the fleet registry, with what its runner last said (plan 259 §15.11, the machines page; plan 409).
  get "/seats" do
    ok(conn, %{seats: Wire.seats()})
  end

  # The house's durable records (plan 392 step 3), as last read from their own doors.
  get "/records" do
    ok(conn, %{reads: Plane.Records.last_reads()})
  end

  get "/records/jobs" do
    ok(conn, %{
      jobs: Plane.Records.jobs(),
      reads: Enum.filter(Plane.Records.last_reads(), &(&1.source == "jobs"))
    })
  end

  get "/records/decisions" do
    ok(conn, %{
      decisions: Plane.Records.decisions(),
      reads: Enum.filter(Plane.Records.last_reads(), &(&1.source == "decisions"))
    })
  end

  get "/records/prs" do
    ok(conn, %{
      prs: Plane.Records.prs(),
      reads: Enum.filter(Plane.Records.last_reads(), &(&1.source == "prs"))
    })
  end

  get "/projects" do
    ok(conn, %{projects: Wire.projects()})
  end

  # ── writes: rooms ──────────────────────────────────────────────────────────────────────────────

  post "/rooms/:id/run" do
    write(conn, "run", id, fn ->
      case Threads.run_now(id) do
        {:ok, t} ->
          {:ok, %{"message" => "Started #{id} now, as thread #{t.id}.", "thread_id" => t.id}}

        {:skipped_overlap, t} ->
          {:ok,
           %{
             "message" => "Room #{id} was still busy; thread #{t.id} says so.",
             "thread_id" => t.id
           }}

        {:error, :busy} ->
          {:error, {409, "not_now", "Room #{id} already has a live thread."}}

        {:error, :not_found} ->
          {:error, {404, "not_found", "There is no room named #{id}."}}

        {:error, e} ->
          {:error, {409, "not_now", "Room #{id} cannot run now: #{inspect(e)}."}}
      end
    end)
  end

  post "/rooms/:id/pause" do
    write(conn, "pause", id, fn ->
      case Rooms.pause(id, "operator") do
        {:ok, _} -> {:ok, %{"message" => "Room #{id} is off until you resume it."}}
        _ -> {:error, {404, "not_found", "There is no room named #{id}."}}
      end
    end)
  end

  post "/rooms/:id/resume" do
    write(conn, "resume", id, fn ->
      case Rooms.resume(id) do
        {:ok, _} -> {:ok, %{"message" => "Room #{id} is back on its schedule."}}
        _ -> {:error, {404, "not_found", "There is no room named #{id}."}}
      end
    end)
  end

  post "/rooms/reload" do
    r = Rooms.Loader.reload()

    ok(conn, %{
      ok: true,
      refused: Enum.map(r.refused, fn {id, why} -> %{id: id, why: why} end),
      notes: r.notes
    })
  end

  # ── writes: threads ────────────────────────────────────────────────────────────────────────────

  post "/threads" do
    b = conn.body_params

    write(conn, "create", b["parent_id"], fn ->
      attrs = %{
        text: b["text"],
        title: b["title"],
        project: b["project"],
        seat: b["seat"],
        model: b["model"],
        lanes: b["lanes"],
        parent_id: b["parent_id"],
        pasted: List.wrap(b["pasted"]),
        by: actor(conn)
      }

      case Threads.create_chat(attrs) do
        {:ok, t} ->
          {:ok, %{"message" => "Started thread #{t.id} on #{t.seat}.", "thread_id" => t.id}}

        {:error, :empty} ->
          {:error, {400, "bad_request", "A thread starts with a message; the text was empty."}}

        {:error, {:no_parent, p}} ->
          {:error, {404, "not_found", "There is no parent thread #{p}."}}

        {:error, {:model_refused, m}} ->
          {:error,
           {409, "model_refused", "Model #{m} is not in the catalogue, so it is refused."}}
      end
    end)
  end

  post "/threads/:id/retry" do
    write(conn, "retry", id, fn ->
      thread_act(Threads.retry(id, actor(conn)), "Retrying thread #{id} as a new run.")
    end)
  end

  post "/threads/:id/dismiss" do
    write(conn, "dismiss", id, fn ->
      thread_act(
        Threads.dismiss(id, actor(conn)),
        "Dismissed thread #{id}; it is archived, not a success."
      )
    end)
  end

  post "/threads/:id/archive" do
    write(conn, "archive", id, fn ->
      thread_act(Threads.dismiss(id, actor(conn)), "Archived thread #{id}.")
    end)
  end

  for {verb, field, value, said} <- [
        {"pin", :pinned, true, "Pinned"},
        {"unpin", :pinned, false, "Unpinned"},
        {"hide", :hidden, true, "Hid"},
        {"unhide", :hidden, false, "Showed"}
      ] do
    post "/threads/:id/#{verb}" do
      write(conn, unquote(verb), id, fn ->
        case Threads.set_flag(id, unquote(field), unquote(value)) do
          {:ok, _} -> {:ok, %{"message" => "#{unquote(said)} thread #{id}.", "thread_id" => id}}
          _ -> {:error, {404, "not_found", "There is no thread #{id}."}}
        end
      end)
    end
  end

  post "/threads/:id/messages" do
    b = conn.body_params

    write(conn, "send", id, fn ->
      t = Threads.get(id)

      cond do
        is_nil(t) ->
          {:error, {404, "not_found", "There is no thread #{id}."}}

        not is_binary(b["text"]) or String.trim(b["text"]) == "" ->
          {:error, {400, "bad_request", "The message is empty."}}

        b["mode"] == "steer" ->
          case Plane.Window.steer(t, b["text"], actor(conn)) do
            {:ok, m} ->
              {:ok,
               %{
                 "message" => "Sent to the running turn of #{id}.",
                 "thread_id" => id,
                 "message_id" => m.id
               }}

            {:error, _} ->
              {:error,
               {409, "not_now",
                "A room's thread does not take messages; run the room again instead."}}
          end

        true ->
          with {:ok, kept} <- attachments(id, b["attachments"]),
               {:ok, m} <-
                 Threads.queue_message(id, b["text"],
                   by: actor(conn),
                   pasted: List.wrap(b["pasted"]),
                   attachments: kept
                 ) do
            {:ok,
             %{"message" => "Queued for thread #{id}.", "thread_id" => id, "message_id" => m.id}}
          else
            {:bad, why} ->
              {:error, {400, "bad_request", why}}

            {:error, :not_found} ->
              {:error, {404, "not_found", "There is no thread #{id}."}}

            {:error, :not_now} ->
              {:error,
               {409, "not_now",
                "A room's thread does not take messages; run the room again instead."}}
          end
      end
    end)
  end

  post "/threads/:id/fork" do
    write(conn, "fork", id, fn ->
      case Threads.get(id) do
        nil ->
          {:error, {404, "not_found", "There is no thread #{id}."}}

        t ->
          case Plane.Window.fork(t, conn.body_params["at_seq"] || t.event_seq, actor(conn)) do
            {:ok, f} ->
              {:ok, %{"message" => "Forked #{id} into #{f.id}.", "thread_id" => f.id}}

            {:error, e} ->
              {:error, {409, "not_now", "Thread #{id} cannot be forked: #{inspect(e)}."}}
          end
      end
    end)
  end

  post "/threads/:id/move" do
    b = conn.body_params

    write(conn, "move", id, fn ->
      case Threads.get(id) && Plane.Window.move(Threads.get(id), b["to"], b["value"]) do
        nil ->
          {:error, {404, "not_found", "There is no thread #{id}."}}

        {:ok, _} ->
          {:ok, %{"message" => "Moved #{id} to #{b["to"]} #{b["value"]}.", "thread_id" => id}}

        {:error, :not_now} ->
          {:error,
           {409, "not_now", "A running thread is not moved; stop it or wait for its turn to end."}}

        {:error, {:unknown, why}} ->
          {:error, {400, "bad_request", why <> "."}}
      end
    end)
  end

  post "/threads/:id/queue/:msg/edit" do
    write(conn, "edit", msg, fn ->
      queue_act(
        Threads.edit_message(id, msg, conn.body_params["text"] || ""),
        "Changed the queued message.",
        id
      )
    end)
  end

  post "/threads/:id/queue/:msg/cancel" do
    write(conn, "cancel", msg, fn ->
      queue_act(Threads.cancel_message(id, msg), "Cancelled the queued message.", id)
    end)
  end

  post "/threads/:id/settings" do
    b = conn.body_params

    write(conn, "settings", id, fn ->
      case Threads.settings(id, Map.take(b, ["model", "effort", "mode"])) do
        {:ok, _} ->
          {:ok,
           %{"message" => "The next turn of #{id} uses the new settings.", "thread_id" => id}}

        {:error, {:model_refused, m}} ->
          {:error,
           {409, "model_refused", "Model #{m} is not in the catalogue, so it is refused."}}

        {:error, :bad} ->
          {:error,
           {400, "bad_request", "Effort is low, medium or high; mode is ask, plan or act."}}

        {:error, :not_found} ->
          {:error, {404, "not_found", "There is no thread #{id}."}}
      end
    end)
  end

  for {verb, kind} <- [{"stop", :stop}, {"interrupt", :interrupt}] do
    post "/threads/:id/#{verb}" do
      write(conn, unquote(verb), id, fn ->
        case Threads.stop(id, unquote(kind), actor(conn)) do
          {:ok, _} ->
            {:ok, %{"message" => "Asked thread #{id} to #{unquote(verb)}.", "thread_id" => id}}

          {:error, :not_found} ->
            {:error, {404, "not_found", "There is no thread #{id}."}}

          {:error, :not_now} ->
            {:error, {409, "not_now", "Thread #{id} has no turn to #{unquote(verb)}."}}
        end
      end)
    end
  end

  post "/threads/:id/pause" do
    write(conn, "pause", id, fn ->
      hold_act(Threads.hold(id, actor(conn)), "Thread #{id} holds after its current turn.", id)
    end)
  end

  post "/threads/:id/resume" do
    write(conn, "resume", id, fn ->
      hold_act(Threads.resume(id, actor(conn)), "Thread #{id} goes on.", id)
    end)
  end

  post "/threads/:id/queue/:msg/send_now" do
    write(conn, "send_now", msg, fn ->
      queue_act(Threads.send_now(id, msg), "That message is next.", id)
    end)
  end

  post "/threads/:id/questions/:q/answer" do
    write(conn, "answer", q, fn ->
      case Plane.Asks.answer_question(id, q, conn.body_params["option"], actor(conn)) do
        {:ok, _} ->
          {:ok, %{"message" => "Answered #{q}; the thread goes on.", "thread_id" => id}}

        {:error, :bad_option} ->
          {:error, {400, "bad_request", "That is not one of the question's options."}}

        {:error, :not_found} ->
          {:error, {404, "not_found", "There is no question #{q} on thread #{id}."}}

        {:error, _} ->
          {:error, {409, "not_now", "Question #{q} is already answered."}}
      end
    end)
  end

  for {verb, verdict} <- [{"approve", "approved"}, {"reject", "rejected"}] do
    post "/threads/:id/plan/#{verb}" do
      write(conn, "plan_" <> unquote(verb), id, fn ->
        plan =
          Plane.Asks.for_thread(id, ["plan"])
          |> Enum.filter(&(&1.state == "waiting"))
          |> List.last()

        case plan &&
               Plane.Asks.decide_plan(
                 id,
                 plan.id,
                 unquote(verdict),
                 conn.body_params["note"],
                 actor(conn)
               ) do
          {:ok, _} ->
            {:ok,
             %{
               "message" => "The plan is #{unquote(verdict)}; the thread goes on.",
               "thread_id" => id
             }}

          _ ->
            {:error, {409, "not_now", "Thread #{id} has no plan waiting for approval."}}
        end
      end)
    end
  end

  post "/secret-requests/:id/fulfilled" do
    write(conn, "fulfilled", id, fn ->
      if Map.has_key?(conn.body_params, "value") do
        {:error,
         {400, "never_a_value",
          "The plane never takes a secret's value; set it in the vault through the desk's form."}}
      else
        case Plane.Asks.secret_fulfilled(id, conn.body_params["name"], actor(conn)) do
          {:ok, _} ->
            {:ok,
             %{"message" => "The thread may go on; it reads the secret from the vault by name."}}

          {:error, :wrong_name} ->
            {:error, {400, "bad_request", "That is not the name this request asked for."}}

          {:error, :not_found} ->
            {:error, {404, "not_found", "There is no secret request #{id}."}}

          {:error, _} ->
            {:error, {409, "not_now", "Secret request #{id} is already settled."}}
        end
      end
    end)
  end

  # ── the runners' road (plan 259 §15.12) ──────────────────────────────────────────────────────

  post "/runner/claim" do
    b = conn.body_params

    if own_seat?(conn, b["seat"]) do
      ok(conn, %{
        orders:
          Work.claim(
            b["seat"] || "",
            min(int(b["n"], 1), 8),
            b["executor"] || "runner:" <> (b["seat"] || "?")
          )
      })
    else
      err(conn, 403, "forbidden", "A seat claims only its own work.")
    end
  end

  post "/runner/heartbeat" do
    ids = List.wrap(conn.body_params["run_ids"])

    if own_runs?(conn, ids) do
      stops =
        Work.heartbeat(
          ids,
          Map.put(
            conn.body_params["status"] || %{},
            "seat",
            conn.assigns[:seat] || (conn.body_params["status"] || %{})["seat"]
          )
        )

      ok(conn, %{ok: true, stops: stops})
    else
      err(conn, 403, "forbidden", "A seat reports only on its own runs.")
    end
  end

  post "/runner/report" do
    b = conn.body_params
    run_ids = List.wrap(b["run_ids"] || b["run_id"])

    if own_runs?(conn, run_ids) do
      result =
        case b["op"] do
          "event" ->
            Work.event(b["thread_id"], b["run_id"], b["type"], b["data"] || %{}, b["request_id"])

          "note" ->
            Work.note(b["run_id"], b["changes"] || %{})

          "finish" ->
            Work.finish(b["run_id"], b["result"] || %{})

          "recover" ->
            {:ok, Work.recover(List.wrap(b["run_ids"]))}

          _ ->
            {:error, :bad_op}
        end

      case result do
        {:error, :not_found} ->
          err(conn, 404, "not_found", "The plane holds no such run or thread.")

        {:error, :bad_op} ->
          err(conn, 400, "bad_request", "Unknown report.")

        _ ->
          ok(conn, %{ok: true})
      end
    else
      err(conn, 403, "forbidden", "A seat reports only on its own runs.")
    end
  end

  match _ do
    err(conn, 404, "not_found", "No such route.")
  end

  # ── helpers ────────────────────────────────────────────────────────────────────────────────────

  defp write(conn, action, target, fun) do
    request_id = conn.body_params["request_id"]

    case Receipts.once(request_id, action, target, actor(conn), fun) do
      {:ok, receipt, resp, _} ->
        if target && action not in ["create", "edit", "cancel"] && Repo.get(Thread, target || "") do
          Threads.event(target, nil, "operator.action", %{
            "action" => action,
            "by" => actor(conn),
            "summary" => "#{action} by #{actor(conn)}"
          })
        end

        ok(conn, Map.merge(%{"ok" => true, "receipt" => Receipts.to_map(receipt)}, resp))

      {:error, {status, code, msg}} ->
        err(conn, status, code, msg)

      {:error, e} ->
        err(conn, 500, "failed", "The plane could not do it: #{inspect(e)}.")
    end
  end

  defp thread_act({:ok, t}, msg), do: {:ok, %{"message" => msg, "thread_id" => t.id}}

  defp thread_act({:error, :not_found}, _),
    do: {:error, {404, "not_found", "There is no such thread."}}

  defp thread_act({:error, :system}, _),
    do: {:error, {409, "not_now", "The plane's own keeper retries this; dismiss it when read."}}

  defp thread_act({:error, :busy}, _),
    do: {:error, {409, "not_now", "Its room already has a live thread."}}

  defp thread_act({:error, {:not_open, s}}, _),
    do: {:error, {409, "not_now", "The thread is #{s}, not open."}}

  defp hold_act({:ok, _}, msg, id), do: {:ok, %{"message" => msg, "thread_id" => id}}

  defp hold_act({:error, :not_found}, _, id),
    do: {:error, {404, "not_found", "There is no thread #{id}."}}

  defp hold_act({:error, :not_now}, _, id),
    do: {:error, {409, "not_now", "Thread #{id} cannot do that now."}}

  defp queue_act({:ok, _}, msg, id), do: {:ok, %{"message" => msg, "thread_id" => id}}

  defp queue_act({:error, :not_now}, _, _),
    do: {:error, {409, "not_now", "That message is no longer queued."}}

  defp queue_act({:error, :not_found}, _, _),
    do: {:error, {404, "not_found", "There is no such queued message."}}

  defp attachments(_id, nil), do: {:ok, []}
  defp attachments(_id, []), do: {:ok, []}

  defp attachments(id, list) when is_list(list) do
    case Plane.Window.keep_attachments(id, list) do
      {:ok, kept} -> {:ok, kept}
      {:error, why} -> {:bad, why}
    end
  end

  defp attachments(_, _), do: {:bad, "attachments must be a list"}

  defp actor(conn), do: get_req_header(conn, "x-bilskirnir-actor") |> List.first() || "operator"

  defp int(nil, d), do: d
  defp int(n, _) when is_integer(n), do: n

  defp int(s, d) do
    case Integer.parse(to_string(s)) do
      {n, ""} when n >= 0 -> n
      _ -> d
    end
  end

  def ok(conn, body), do: send_json(conn, 200, body)

  def err(conn, status, code, message),
    do: send_json(conn, status, %{ok: false, error: %{code: code, message: message}})

  def send_json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-cache")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end

  defp auth(conn, _) do
    api = System.get_env("PLANE_API_TOKEN")
    runner = runner_token()
    runner_route? = match?(["runner" | _], conn.path_info)
    given = bearer(conn)
    seat = ward_seat(conn)

    cond do
      conn.method != "GET" and get_req_header(conn, "origin") != [] ->
        err(conn, 403, "forbidden", "The plane's API is not for a browser page.")

      # Through the record doors' ward (plan 259 §15.12): the ward checked the seat's token and names the seat.
      runner_route? and seat != nil ->
        assign(conn, :seat, seat)

      runner_route? and runner in [nil, ""] and api in [nil, ""] ->
        conn

      runner_route? ->
        if Enum.any?(
             [runner, api],
             &((&1 not in [nil, ""] and given) && Plug.Crypto.secure_compare(given, &1))
           ),
           do: conn,
           else:
             err(
               conn,
               401,
               "unauthorized",
               "A runner needs the plane's runner token, or the record doors' ward."
             )

      api in [nil, ""] ->
        conn

      given && Plug.Crypto.secure_compare(given, api) ->
        conn

      true ->
        err(conn, 401, "unauthorized", "The plane's API needs its token.")
    end
  end

  # The ward listens on loopback and is the only one that may say X-Ymir-Seat; the plane believes it only when told
  # to (PLANE_TRUST_DOOR_WARD=1) and only from loopback.
  defp ward_seat(conn) do
    trusted? =
      System.get_env("PLANE_TRUST_DOOR_WARD") in ["1", "true"] or
        Application.get_env(:plane, :trust_door_ward) == true

    loopback? = conn.remote_ip in [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}]

    case (trusted? and loopback?) && get_req_header(conn, "x-ymir-seat") do
      [s] when s != "" -> if Regex.match?(~r/^[a-z0-9][a-z0-9._-]{0,62}$/, s), do: s
      _ -> nil
    end
  end

  # A seat that came through the ward claims only its own work and reports only on its own runs.
  defp own_seat?(conn, seat), do: conn.assigns[:seat] in [nil, seat]

  defp own_runs?(conn, run_ids) do
    case conn.assigns[:seat] do
      nil ->
        true

      seat ->
        Work.runs_of_executor?(
          List.wrap(run_ids) |> Enum.filter(&is_integer/1),
          "runner:" <> seat
        )
    end
  end

  defp runner_token do
    case System.get_env("PLANE_RUNNER_TOKEN_FILE") do
      f when is_binary(f) and f != "" ->
        case File.read(f),
          do: (
            {:ok, t} -> String.trim(t)
            _ -> nil
          )

      _ ->
        System.get_env("PLANE_RUNNER_TOKEN")
    end
  end

  defp bearer(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> t] -> t
      _ -> nil
    end
  end
end
