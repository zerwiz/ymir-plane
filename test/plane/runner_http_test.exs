defmodule Plane.RunnerHttpTest do
  @moduledoc "A runner on another seat: over HTTP, with its outbox on disk, through a plane that goes away and comes back."
  use Plane.HomeCase
  alias Plane.Runner.{Exec, Outbox}
  alias Plane.Runner.Link.Http

  setup %{home: home} do
    support = Path.expand("../support", __DIR__)
    # A port the system says is free, not a guess.
    {:ok, sock} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(sock)
    :gen_tcp.close(sock)
    System.put_env("PLANE_PI_BIN", Path.join(support, "fake-pi"))
    System.put_env("PLANE_STATE_DIR", Path.join(home, "state"))
    System.put_env("PLANE_OUTBOX_DIR", Path.join(home, "outbox"))
    System.put_env("PLANE_URL", "http://127.0.0.1:#{port}")
    System.put_env("PLANE_RUNNER_TOKEN", "runner-" <> "test-secret")
    Application.put_env(:ymir_plane, :catalog, Path.join(support, "fake-catalog"))

    on_exit(fn ->
      for v <- ~w(PLANE_PI_BIN PLANE_STATE_DIR PLANE_OUTBOX_DIR PLANE_URL PLANE_RUNNER_TOKEN),
          do: System.delete_env(v)

      Application.delete_env(:ymir_plane, :catalog)
    end)

    {:ok, port: port}
  end

  defp plane_up(port) do
    {:ok, pid} =
      Bandit.start_link(
        plug: Plane.Web.Router,
        ip: {127, 0, 0, 1},
        port: port,
        startup_log: false
      )

    pid
  end

  defp plane_down(pid) do
    Process.unlink(pid)
    ref = Process.monitor(pid)
    Process.exit(pid, :shutdown)
    receive do: ({:DOWN, ^ref, _, _, _} -> :ok)
  end

  test "a turn run while the plane is away is reported, once, when it returns", %{port: port} do
    {:ok, t} = Threads.create_chat(%{text: "MODE=done", seat: "seat-a", model: "test/model"})
    start_supervised!(Outbox)

    bandit = plane_up(port)
    assert [order] = Http.claim("seat-a", 2)
    assert order["kind"] == "turn" and order["thread"]["id"] == t.id
    assert Threads.get(t.id).state == "running"
    plane_down(bandit)

    # The seat keeps working with the plane gone; its reports wait on disk.
    Exec.run(order, Http)
    assert Outbox.flush_now() > 0
    assert Threads.get(t.id).state == "running"
    assert Http.claim("seat-a", 1) == []

    _bandit = plane_up(port)
    assert Outbox.flush_now() == 0
    t = Threads.get(t.id)
    assert t.state == "archived"
    seqs = Threads.events(t.id) |> Enum.map(& &1.seq)
    assert seqs == Enum.uniq(seqs)
    n = length(seqs)

    # A resend of everything (a lost answer) changes nothing.
    Http.finish(order["run"]["id"], %{"verdict" => "proven"})

    Http.event(
      t.id,
      order["run"]["id"],
      "agent.message",
      %{"summary" => "again"},
      "r#{order["run"]["id"]}-1"
    )

    assert Outbox.flush_now() == 0
    assert length(Threads.events(t.id)) == n
    assert Threads.get(t.id).state == "archived"
  end

  test "the runner's road needs the runner token", %{port: port} do
    plane_up(port)
    url = ~c"http://127.0.0.1:#{port}/api/v1/runner/claim"

    ask = fn headers ->
      :httpc.request(
        :post,
        {url, headers, ~c"application/json", ~s({"seat":"seat-a","n":1})},
        [],
        []
      )
    end

    assert {:ok, {{_, 401, _}, _, _}} =
             ask.([{~c"authorization", ~c"Bear" ++ ~c"er a-wrong-token-value"}])

    assert {:ok, {{_, 401, _}, _, _}} = ask.([])
    assert {:ok, %{"orders" => []}} = Http.post("/api/v1/runner/claim", %{seat: "seat-a", n: 1})
  end

  test "a runner that restarted names the runs it held; the plane opens them as plane_restart" do
    {:ok, t} = Threads.create_chat(%{text: "MODE=sleep", seat: "seat-b", model: "test/model"})
    [order] = Plane.Work.claim("seat-b", 1, "runner:seat-b")
    assert [_] = Plane.Work.recover([order["run"]["id"]])
    assert %{state: "open", reason: "plane_restart"} = Threads.get(t.id)
    # A second recover of the same run changes nothing.
    assert [] = Plane.Work.recover([order["run"]["id"]])
  end
end
