defmodule Plane.DecisionsTest do
  @moduledoc "Needs you is the decisions ledger (plan 388): an open thread is asked once; his retry or dismiss answers it."
  use Plane.HomeCase

  setup %{home: home} do
    log = Path.join(home, "decisions.log")
    System.put_env("FAKE_DECISIONS", log)
    Application.put_env(:plane, :decision_door, Path.expand("../support/fake-decision", __DIR__))
    Application.put_env(:plane, :decisions, :on)

    on_exit(fn ->
      System.delete_env("FAKE_DECISIONS")
      Application.delete_env(:plane, :decision_door)
      Application.delete_env(:plane, :decisions)
    end)

    command_room(
      home,
      "bad",
      "0 * * * *",
      ~s(["sh", "-c", "exit 5"]),
      "retry: { delays: [], pause_after: 9 }"
    )

    Loader.load_all()
    {:ok, log: log}
  end

  defp calls(log),
    do:
      case(File.read(log),
        do: (
          {:ok, c} -> String.split(c, "\n", trim: true)
          _ -> []
        )
      )

  test "an open thread is asked once in the ledger, with a recommendation; a retry answers it", %{
    log: log
  } do
    {:ok, t} = Threads.run_now("bad")
    drain()
    t = Threads.get(t.id)
    assert {t.state, t.decision_id} == {"open", "D-0007"}
    assert [ask] = calls(log)
    assert ask =~ "ask" and ask =~ "thread #{t.id}" and ask =~ "Retry it, or dismiss it?"
    assert ask =~ "--recommend Retry #{t.id}" and ask =~ "--kind judgement"

    {:ok, _} = Threads.retry(t.id, "the operator")
    assert [_, answer] = calls(log)
    assert answer =~ "answer D-0007 retry --word the operator in the plane"
    assert Enum.any?(Threads.events(t.id), &(&1.type == "decision.answered"))
  end

  test "a dismiss answers it too, and the need carries its decision id", %{log: log} do
    {:ok, t} = Threads.run_now("bad")
    drain()
    assert [%{decision_id: "D-0007"}] = Plane.Web.Wire.needs()
    {:ok, _} = Threads.dismiss(t.id, "the operator")
    assert Enum.at(calls(log), 1) =~ "answer D-0007 dismiss"
  end

  test "off by default: nothing is written to the ledger", %{log: log} do
    Application.delete_env(:plane, :decisions)
    {:ok, t} = Threads.run_now("bad")
    drain()
    assert %{state: "open", decision_id: nil} = Threads.get(t.id)
    assert calls(log) == []
  end
end
