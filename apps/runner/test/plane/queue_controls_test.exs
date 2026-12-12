defmodule Plane.QueueControlsTest do
  @moduledoc "The handles on the queue (plan 259 §15.4 C13, §15.11 row 7): stop, interrupt, pause, resume, send now."
  use Plane.RunnerCase
  alias Plane.Runner.{Exec, Loop}
  alias Plane.Runner.Link.Local

  setup %{home: home} do
    support = Path.expand("../support", __DIR__)
    System.put_env("PLANE_PI_BIN", Path.join(support, "fake-pi"))
    System.put_env("PLANE_STATE_DIR", Path.join(home, "state"))
    Application.put_env(:plane, :catalog, Path.join(support, "fake-catalog"))

    on_exit(fn ->
      for v <- ~w(PLANE_PI_BIN PLANE_STATE_DIR), do: System.delete_env(v)
      Application.delete_env(:plane, :catalog)
    end)

    :ok
  end

  # Start one turn in the background, as the runner's loop would, and wait until its process stands.
  defp live_turn(text) do
    {:ok, t} = Threads.create_chat(%{text: text, model: "test/model"})
    [order] = Local.claim(Plane.Work.default_seat(), 1)
    task = Task.async(fn -> Exec.run(order, Local) end)
    run_id = order["run"]["id"]
    wait_until(fn -> Registry.lookup(Plane.Runner.Live, run_id) != [] end)
    {t, run_id, task}
  end

  defp wait_until(f, n \\ 100) do
    cond do
      f.() -> :ok
      n == 0 -> flunk("timed out")
      true -> Process.sleep(50) && wait_until(f, n - 1)
    end
  end

  # What the runner's heartbeat does: ask the plane, then tell the live runs.
  defp heartbeat(run_id), do: Loop.deliver_stops(Plane.Work.heartbeat([run_id]))

  test "stop ends the turn at once, keeps the history, and opens the thread as stopped; a message goes on" do
    {t, run_id, task} = live_turn("MODE=sleep")
    assert {:ok, _} = Threads.stop(t.id, :stop, "the operator")
    heartbeat(run_id)
    Task.await(task, 10_000)

    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"open", "stopped"}
    assert t.verdict =~ "You stopped this run"
    assert [%{outcome: "stopped"}] = Threads.runs(t.id)

    assert Enum.any?(
             Threads.events(t.id),
             &(&1.type == "operator.action" and &1.data["action"] == "stop")
           )

    {:ok, _} = Threads.queue_message(t.id, "go on")
    assert Threads.get(t.id).state == "queued"
  end

  test "interrupt ends the turn and waits for the next message" do
    {t, run_id, task} = live_turn("MODE=sleep")
    {:ok, _} = Threads.stop(t.id, :interrupt, "the operator")
    heartbeat(run_id)
    Task.await(task, 10_000)
    assert %{state: "waiting", reason: nil} = Threads.get(t.id)
  end

  test "pause holds the thread after its current turn; resume lets it go on; a new message also goes on" do
    {t, _run_id, task} = live_turn("MODE=silentslow")
    {:ok, _} = Threads.hold(t.id, "the operator")
    Task.await(task, 10_000)
    assert %{state: "paused", held: true} = Threads.get(t.id)
    assert Local.claim(Plane.Work.default_seat(), 1) == []
    {:ok, _} = Threads.resume(t.id, "the operator")
    assert %{state: "waiting", held: false} = Threads.get(t.id)

    {:ok, _} = Threads.hold(t.id, "the operator")
    assert %{state: "paused"} = Threads.get(t.id)
    {:ok, _} = Threads.queue_message(t.id, "go on")
    assert %{state: "queued", held: false} = Threads.get(t.id)
  end

  test "send now puts a queued message at the front" do
    {:ok, t} = Threads.create_chat(%{text: "first", model: "test/model"})
    {:ok, _} = Threads.hold(t.id, "the operator")
    {:ok, _m2} = Threads.queue_message(t.id, "second")
    {:ok, m3} = Threads.queue_message(t.id, "third")
    {:ok, _} = Threads.send_now(t.id, m3.id)
    [order] = Local.claim(Plane.Work.default_seat(), 1)
    assert order["message"]["text"] == "third"
  end

  test "stop before the turn starts settles the thread at once" do
    {:ok, t} = Threads.create_chat(%{text: "never run", model: "test/model"})
    {:ok, _} = Threads.stop(t.id, :stop, "the operator")
    assert %{state: "open", reason: "stopped"} = Threads.get(t.id)
    assert Local.claim(Plane.Work.default_seat(), 1) == []
    {:ok, _} = Threads.resume(t.id, "the operator")
    assert %{state: "queued"} = Threads.get(t.id)
  end
end
