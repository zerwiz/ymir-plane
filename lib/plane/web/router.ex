defmodule Plane.Web.Router do
  @moduledoc """
  The plane's loopback API. Reads are open on loopback; writes need `Authorization: Bearer <PLANE_API_TOKEN>` when
  that variable is set, and are always refused from a browser page of another origin.

      GET  /health
      GET  /rooms                         GET /rooms/:id          (with its newest threads)
      GET  /rooms/:id/audit?from=&to=     every slot in the window has exactly one thread
      POST /rooms/:id/run                 POST /rooms/:id/pause   POST /rooms/:id/resume
      POST /rooms/reload
      GET  /threads?room=&state=&parent=&limit=
      GET  /threads/:id                   (runs and events; ?after=<seq> for new events only)
      POST /threads/:id/retry             POST /threads/:id/dismiss   {"by": "<who>"}
  """
  use Plug.Router
  alias Plane.{Rooms, Threads}
  alias Plane.Web.Api

  plug :match
  plug Plug.Parsers, parsers: [:json], json_decoder: Jason, pass: ["application/json"]
  plug :guard_writes
  plug :dispatch

  get "/health" do
    {state, body} = Plane.Health.report()
    json(conn, if(state == :ok, do: 200, else: 503), body)
  end

  get "/rooms" do
    json(conn, 200, %{rooms: Enum.map(Rooms.list(), &Api.room/1)})
  end

  post "/rooms/reload" do
    r = Rooms.Loader.reload()

    json(conn, 200, %{
      refused: Enum.map(r.refused, fn {id, why} -> %{id: id, why: why} end),
      notes: r.notes
    })
  end

  get "/rooms/:id" do
    case Rooms.get(id) do
      nil ->
        json(conn, 404, %{error: "no room #{id}"})

      r ->
        json(conn, 200, %{
          room: Api.room_detail(r),
          threads: Enum.map(Threads.list(room: id, limit: 50), &Api.thread/1)
        })
    end
  end

  get "/rooms/:id/audit" do
    with {:ok, from, _} <- DateTime.from_iso8601(conn.query_params["from"] || ""),
         {:ok, to, _} <- DateTime.from_iso8601(conn.query_params["to"] || "") do
      case Plane.Audit.slots(id, from, to) do
        {:ok, r} -> json(conn, 200, r)
        {:error, e} -> json(conn, 404, %{error: inspect(e)})
      end
    else
      _ -> json(conn, 400, %{error: "audit needs from and to as ISO 8601 times"})
    end
  end

  post "/rooms/:id/run" do
    case Threads.run_now(id) do
      {:ok, t} -> json(conn, 201, %{thread: Api.thread(t)})
      {:error, :busy} -> json(conn, 409, %{error: "room #{id} already has a live thread"})
      {:error, :not_found} -> json(conn, 404, %{error: "no room #{id}"})
      {:error, e} -> json(conn, 409, %{error: inspect(e)})
    end
  end

  post "/rooms/:id/pause" do
    reply_room(conn, Rooms.pause(id, conn.body_params["reason"] || "paused by the operator"))
  end

  post "/rooms/:id/resume" do
    reply_room(conn, Rooms.resume(id))
  end

  get "/threads" do
    p = conn.query_params

    filters =
      [
        room: p["room"],
        state: p["state"],
        parent: p["parent"],
        limit: parse_int(p["limit"], 200) |> min(1000)
      ]

    json(conn, 200, %{threads: Enum.map(Threads.list(filters), &Api.thread/1)})
  end

  get "/threads/:id" do
    case Threads.get(id) do
      nil ->
        json(conn, 404, %{error: "no thread #{id}"})

      t ->
        after_seq = parse_int(conn.query_params["after"], 0)

        json(conn, 200, %{
          thread: Api.thread(t),
          runs: Enum.map(Threads.runs(id), &Api.run/1),
          events: Enum.map(Threads.events(id, after_seq), &Api.event/1)
        })
    end
  end

  post "/threads/:id/retry" do
    case Threads.retry(id, conn.body_params["by"] || "operator") do
      {:ok, t} -> json(conn, 200, %{thread: Api.thread(t)})
      {:error, :not_found} -> json(conn, 404, %{error: "no thread #{id}"})
      {:error, e} -> json(conn, 409, %{error: inspect(e)})
    end
  end

  post "/threads/:id/dismiss" do
    case Threads.dismiss(id, conn.body_params["by"] || "") do
      {:ok, t} -> json(conn, 200, %{thread: Api.thread(t)})
      {:error, :not_found} -> json(conn, 404, %{error: "no thread #{id}"})
      {:error, e} -> json(conn, 409, %{error: inspect(e)})
    end
  end

  match _ do
    json(conn, 404, %{error: "not found"})
  end

  # ── helpers ──

  defp reply_room(conn, {:ok, r}), do: json(conn, 200, %{room: Api.room(r)})
  defp reply_room(conn, {:error, :not_found}), do: json(conn, 404, %{error: "no such room"})

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-cache")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end

  defp parse_int(nil, d), do: d

  defp parse_int(s, d) do
    case Integer.parse(s) do
      {n, ""} when n >= 0 -> n
      _ -> d
    end
  end

  defp guard_writes(%{method: "GET"} = conn, _), do: conn

  defp guard_writes(conn, _) do
    token = System.get_env("PLANE_API_TOKEN")
    origin = get_req_header(conn, "origin") |> List.first()

    cond do
      origin != nil ->
        json(conn, 403, %{error: "the plane's API is not for a browser page"})

      token not in [nil, ""] and not authorized?(conn, token) ->
        json(conn, 401, %{error: "a write needs the plane's token"})

      true ->
        conn
    end
  end

  defp authorized?(conn, token) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> given] -> Plug.Crypto.secure_compare(given, token)
      _ -> false
    end
  end
end
