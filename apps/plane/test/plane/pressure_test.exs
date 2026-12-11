defmodule Plane.PressureTest do
  use ExUnit.Case, async: true
  alias Plane.Pressure

  defp mem(mb), do: "MemTotal:       16000000 kB\nMemAvailable:   #{mb * 1024} kB\n"

  test "room to work: plenty of memory, low load" do
    assert %{busy: false, free_mb: 8000, load_per_core: 0.25} =
             Pressure.judge(mem(8000), "2.00 1.0 1.0 1/100 1", 8)
  end

  test "short of memory is busy, and says how short" do
    assert %{busy: true, why: why} = Pressure.judge(mem(900), "0.1 0 0 1/1 1", 8)
    assert why =~ "900 MB of memory free"
  end

  test "overloaded is busy, per core" do
    assert %{busy: true, why: why} = Pressure.judge(mem(8000), "20.0 1 1 1/1 1", 8)
    assert why =~ "load 2.5 per core"
  end

  test "unreadable files are not a reason to stop" do
    assert %{busy: false, free_mb: nil} = Pressure.judge("", "", 4)
  end

  test "a run's scope carries its memory cap, a lower CPU share, and its quota when the room has one" do
    Application.put_env(:plane, :process_mode, :scope)
    on_exit(fn -> Application.put_env(:plane, :process_mode, :group) end)
    {argv, "plane-run-9.scope"} = Plane.Runs.Process.wrap(["true"], 9, "512M", "150%")
    assert Enum.chunk_every(argv, 2, 1) |> Enum.any?(&(&1 == ["-p", "MemoryMax=512M"]))
    assert "CPUWeight=50" in argv and "CPUQuota=150%" in argv
    {argv, _} = Plane.Runs.Process.wrap(["true"], 9, "512M")
    refute Enum.any?(argv, &String.starts_with?(&1, "CPUQuota="))
  end
end
