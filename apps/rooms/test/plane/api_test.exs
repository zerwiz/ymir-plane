defmodule Plane.ApiTest do
  use Plane.HomeCase
  import Plug.Test
  import Plug.Conn

  def call(method, path, body \\ nil, headers \\ []) do
    conn = conn(method, path, body && Jason.encode!(body))
    conn = if body, do: put_req_header(conn, "content-type", "application/json"), else: conn
    conn = Enum.reduce(headers, conn, fn {k, v}, c -> put_req_header(c, k, v) end)
    c = Plane.Web.Router.call(conn, Plane.Web.Router.init([]))
    {c.status, Jason.decode!(c.resp_body)}
  end

  test "rooms and threads read and steer over /api/v1, in the contract's shapes", %{home: home} do
    command_room(home, "api", "0 * * * *", ~s(["true"]))
    Loader.load_all()

    assert {200, %{"ok" => true}} = call(:get, "/health")
    assert {200, %{"rooms" => [room]}} = call(:get, "/api/v1/rooms")

    for k <-
          ~w(id title kind place project schedule paused pause_reason next_due_at last_success_at fresh_within stale consecutive_failures open_threads running_threads lanes writer seat),
        do: assert(Map.has_key?(room, k), k)

    assert {200, %{"ok" => true, "receipt" => r1, "thread_id" => tid}} =
             call(:post, "/api/v1/rooms/api/run", %{"request_id" => "once-1"})

    assert {200, %{"receipt" => ^r1, "thread_id" => ^tid}} =
             call(:post, "/api/v1/rooms/api/run", %{"request_id" => "once-1"})

    assert length(Threads.list(room: "api")) == 1

    assert {409, %{"ok" => false, "error" => %{"code" => "not_now"}}} =
             call(:post, "/api/v1/rooms/api/run", %{})

    drain()

    assert {200, %{"thread" => t}} = call(:get, "/api/v1/threads/#{tid}")
    assert t["state"] == "archived"
    assert Enum.all?(t["events"], &(&1["data"]["summary"] not in [nil, ""]))

    # Every kind the plane writes travels as one of the contract's event types.
    contract =
      ~w(run.started agent.message user.message tool.call tool.result usage proof.result verdict state.changed operator.action secret.requested)

    kinds =
      ~w(run.prepared agent.settled agent.error agent.retry command.output lane.refused retry.scheduled slot.missed child.started child.finished landed arm.lost arm.seated arm.back decision.asked decision.answered lane.next limit.wait steer.delivered shadow)

    for k <- kinds,
        do:
          assert(
            Plane.Web.Wire.event(%Plane.Threads.Event{
              seq: 1,
              type: k,
              data: %{},
              at: DateTime.utc_now()
            }).type in contract,
            k
          )

    for k <-
          ~w(runs proofs events events_next queue wake secret_requests questions plan sign_ins context tree models actions),
        do: assert(Map.has_key?(t, k), k)

    assert {200, %{"events" => [_ | _], "next" => n}} =
             call(:get, "/api/v1/threads/#{tid}/events?after=0")

    assert {200, %{"events" => []}} = call(:get, "/api/v1/threads/#{tid}/events?after=#{n}")

    assert {200, %{"rooms" => [%{"paused" => true, "pause_reason" => "operator"}]}} =
             call(:post, "/api/v1/rooms/api/pause", %{}) && call(:get, "/api/v1/rooms")

    assert {200, _} = call(:post, "/api/v1/rooms/api/resume", %{})
    assert {404, %{"error" => %{"code" => "not_found"}}} = call(:get, "/api/v1/rooms/nope")
    assert {400, _} = call(:get, "/api/v1/threads/#{tid}/file?path=../../etc/passwd")
    # the refusal does not depend on the thread: a `..` asked of no thread is still a bad request
    assert {400, %{"error" => %{"code" => "bad_path"}}} =
             call(:get, "/api/v1/threads/no-such-thread/file?path=../../etc/passwd")

    assert {404, %{"error" => %{"code" => "not_found"}}} =
             call(:get, "/api/v1/threads/no-such-thread/file?path=README.md")

    assert {200, %{"state" => "none"}} = call(:get, "/api/v1/threads/#{tid}/pr")
    assert {200, %{"needs" => []}} = call(:get, "/api/v1/needs")

    assert {200, %{"projects" => [%{"id" => "example-project", "rooms" => []}]}} =
             call(:get, "/api/v1/projects")
  end

  test "an open thread is a need, with what failed and what to do", %{home: home} do
    command_room(
      home,
      "bad",
      "0 * * * *",
      ~s(["sh", "-c", "exit 4"]),
      "retry: { delays: [], pause_after: 9 }"
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("bad")
    drain()

    assert {200, %{"needs" => [%{"kind" => "open_thread", "thread_id" => id, "sentence" => s}]}} =
             call(:get, "/api/v1/needs")

    assert id == t.id and s =~ "crash"

    assert {200, %{"thread" => %{"verdict" => %{"what" => w, "todo" => todo}, "actions" => acts}}} =
             call(:get, "/api/v1/threads/#{t.id}")

    assert w =~ "code 4" and todo =~ "retry"
    assert "retry" in acts and "dismiss" in acts
  end

  test "with a token set, every route needs it; a browser page's write is refused", %{home: home} do
    command_room(home, "w", "0 * * * *", ~s(["true"]))
    Loader.load_all()
    token = "test-" <> "token-value"
    System.put_env("PLANE_API_TOKEN", token)
    on_exit(fn -> System.delete_env("PLANE_API_TOKEN") end)
    bearer = {"authorization", "Bear" <> "er " <> token}

    assert {401, _} = call(:get, "/api/v1/rooms")
    assert {200, _} = call(:get, "/api/v1/rooms", nil, [bearer])
    assert {200, _} = call(:post, "/api/v1/rooms/w/pause", %{}, [bearer])

    assert {403, _} =
             call(:post, "/api/v1/rooms/w/resume", %{}, [
               bearer,
               {"origin", "https://example.org"}
             ])

    assert {200, _} = call(:get, "/health")
  end
end
