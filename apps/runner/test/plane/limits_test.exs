defmodule Plane.LimitsRunTest do
  @moduledoc "Retry at the limit, then lane fallback (plan 259 §15.4 C28, §15.5 row 10): a limit costs a delay, never the run."
  use Plane.RunnerCase

  setup %{home: home} do
    support = Path.expand("../support", __DIR__)

    File.write!(
      Path.join(home, "bilskirnir/lanes.yaml"),
      "lanes:\n  pi: { harness: pi }\n  pi-b: { harness: pi }\n"
    )

    env = %{
      "PLANE_PI_BIN" => Path.join(support, "fake-pi"),
      "PLANE_STATE_DIR" => Path.join(home, "state"),
      "FAKE_LIMIT_ONCE" => Path.join(home, "limited-once")
    }

    for {k, v} <- env, do: System.put_env(k, v)
    Application.put_env(:plane, :catalog, Path.join(support, "fake-catalog"))

    on_exit(fn ->
      for {k, _} <- env, do: System.delete_env(k)
      Application.delete_env(:plane, :catalog)
    end)

    :ok
  end

  defp room(home, id, mode, lanes) do
    room!(
      home,
      id,
      "id: #{id}\nkind: agent\nseat: { lanes: [#{Enum.join(lanes, ", ")}], model: test/model }\nskills: [self-archive]\n",
      %{"prompt.md" => "MODE=#{mode}"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now(id)
    t
  end

  defp due_now(id),
    do:
      Repo.update_all(from(t in Thread, where: t.id == ^id),
        set: [not_before: DateTime.add(DateTime.utc_now(), -1, :second)]
      )

  test "at a limit the run moves to the next lane at once, and is done there", %{home: home} do
    t = room(home, "fallback", "limitonce", ["pi", "pi-b"])
    run_seat()
    t = Threads.get(t.id)
    assert {t.state, t.verdict} == {"archived", "Done: done on the second lane"}

    assert Enum.map(Threads.runs(t.id), &{&1.lane, &1.outcome}) == [
             {"pi", "lane_limit"},
             {"pi-b", "proven"}
           ]

    assert Enum.any?(
             Threads.events(t.id),
             &(&1.type == "lane.next" and &1.data["lane"] == "pi-b")
           )

    assert {t.lane, t.limit_wait_s} == {nil, 0}
  end

  test "every lane at its limit: the thread waits for the reset the provider named, and nothing runs before",
       %{home: home} do
    t = room(home, "allbusy", "limitreset", ["pi", "pi-b"])
    run_seat()
    t = Threads.get(t.id)
    assert {t.state, t.reason, t.lane} == {"queued", "lane_limit", "pi"}
    assert DateTime.diff(t.not_before, DateTime.utc_now()) in 175..215
    assert Enum.map(Threads.runs(t.id), & &1.lane) == ["pi", "pi-b"]
    assert Plane.Runner.Link.Local.claim(Plane.Work.default_seat(), 5) == []
  end

  test "after five rounds of limits it gives up and opens, naming why", %{home: home} do
    t = room(home, "never", "limitreset", ["pi"])

    for _ <- 1..6 do
      run_seat()
      due_now(t.id)
    end

    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"open", "lane_limit"}
    assert t.verdict =~ "for 5 rounds"
    assert length(Threads.runs(t.id)) == 6
    refute Rooms.get("never").paused
  end

  test "a credit limit is never scheduled: it opens at once", %{home: home} do
    t = room(home, "broke", "credit", ["pi", "pi-b"])
    run_seat()
    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"open", "lane_limit"}
    assert t.verdict =~ "credit"
    assert length(Threads.runs(t.id)) == 1
  end

  test "a chat turn at its limit keeps its message, first in line" do
    {:ok, t} = Threads.create_chat(%{text: "MODE=limitreset", model: "test/model"})
    run_seat()
    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"queued", "lane_limit"}
    assert [%{state: "queued"}] = Threads.messages(t.id)
  end
end
