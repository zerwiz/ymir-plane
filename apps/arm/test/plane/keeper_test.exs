defmodule Plane.Arm.KeeperTest do
  @moduledoc "The arm keeper against stand-in doors. The live arm is never touched by these tests."
  use Plane.DataCase, async: false
  alias Plane.Arm.Keeper
  alias Plane.Threads

  setup do
    dir = Path.join(System.tmp_dir!(), "plane-arm-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    support = Path.expand("../support", __DIR__)
    System.put_env("FAKE_ARM", dir)
    Application.put_env(:plane, :arm_door, Path.join(support, "fake-arm-seat"))
    Application.put_env(:plane, :notify_door, Path.join(support, "fake-notify"))

    on_exit(fn ->
      System.delete_env("FAKE_ARM")
      Application.delete_env(:plane, :arm_door)
      Application.delete_env(:plane, :notify_door)
      File.rm_rf(dir)
    end)

    {:ok, dir: dir}
  end

  defp arm(dir, state), do: File.write!(Path.join(dir, "state"), state)

  defp calls(dir) do
    case File.read(Path.join(dir, "calls")) do
      {:ok, c} -> String.split(c, "
", trim: true)
      _ -> []
    end
  end

  defp alerts(dir),
    do:
      case(File.read(Path.join(dir, "alerts")),
        do: (
          {:ok, a} -> String.split(a, "\n", trim: true)
          _ -> []
        )
      )

  defp arm_threads, do: Threads.list() |> Enum.filter(&(&1.trigger == "arm"))

  test "off does nothing at all", %{dir: dir} do
    arm(dir, "lost")
    assert Keeper.tick(Keeper.initial(), :off) == Keeper.initial()
    assert calls(dir) == []
  end

  test "a whole arm is left alone", %{dir: dir} do
    arm(dir, "whole")
    s = Keeper.tick(Keeper.initial(), :supervise)
    assert s.fails == 0 and s.open == nil
    assert calls(dir) == ["status"]
    assert arm_threads() == [] and alerts(dir) == []
  end

  test "off the heart nothing is seated and nothing is said", %{dir: dir} do
    arm(dir, "notheart")
    s = Keeper.tick(Keeper.initial(), :supervise)
    assert s.said_not_heart
    assert calls(dir) == ["status"]
    assert arm_threads() == [] and alerts(dir) == []
  end

  test "a killed arm the plane can seat is noticed and named, archived, with no alert", %{
    dir: dir
  } do
    arm(dir, "lost")
    File.write!(Path.join(dir, "fixable"), "")
    s = Keeper.tick(Keeper.initial(), :supervise)
    assert calls(dir) == ["status", "ensure", "status"]
    assert [t] = arm_threads()
    assert t.state == "archived"
    assert t.verdict =~ "lost (pane none, pi none, lock none, channel none) and seated again"
    assert Enum.map(Threads.events(t.id), & &1.type) |> Enum.take(2) == ["arm.lost", "arm.seated"]
    assert alerts(dir) == []
    assert s.fails == 0
  end

  test "an arm that stays lost opens one thread and rings once; its return is said once", %{
    dir: dir
  } do
    arm(dir, "lost")
    s = Keeper.tick(Keeper.initial(), :supervise)
    assert arm_threads() == [] and alerts(dir) == []
    s = Keeper.tick(s, :supervise)
    assert [t] = arm_threads()
    assert {t.state, t.reason} == {"open", "crash"}
    assert t.verdict =~ "herdr did not start the pane"
    assert [a] = alerts(dir)
    assert a =~ "--severity HIGH" and a =~ "is lost" and a =~ t.id

    s = Keeper.tick(s, :supervise)
    s = Keeper.tick(s, :supervise)
    assert length(arm_threads()) == 1 and length(alerts(dir)) == 1

    arm(dir, "whole")
    s = Keeper.tick(s, :supervise)
    assert s.open == nil
    assert [_, back] = alerts(dir)
    assert back =~ "--severity INFO" and back =~ "whole again"

    # A later success never closes the loss: it stays for him to dismiss, and the keeper takes no retry.
    assert %{state: "open"} = Threads.get(t.id)
    assert Enum.any?(Threads.events(t.id), &(&1.type == "arm.back"))
    assert {:error, :system} = Threads.retry(t.id)
    assert {:error, :not_now} = Threads.queue_message(t.id, "hello")
  end

  test "watch never seats: it only notices and rings", %{dir: dir} do
    arm(dir, "lost")
    File.write!(Path.join(dir, "fixable"), "")
    s = Keeper.tick(Keeper.initial(), :watch)
    _ = Keeper.tick(s, :watch)
    refute "ensure" in calls(dir)
    assert [%{state: "open"}] = arm_threads()
    assert length(alerts(dir)) == 1
  end

  test "a door that cannot answer counts as lost, with its words", %{dir: dir} do
    arm(dir, "broken")
    s = Keeper.tick(Keeper.initial(), :watch)
    _ = Keeper.tick(s, :watch)
    assert [t] = arm_threads()
    assert t.verdict =~ "exited 2" and t.verdict =~ "herdr: command not found"
  end
end
