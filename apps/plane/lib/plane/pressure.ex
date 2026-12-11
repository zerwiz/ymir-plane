defmodule Plane.Pressure do
  @moduledoc """
  Is this machine too busy to take more work? (plan 409: the machine is never overloaded; plan 259 §15.5 row 6.)
  Memory available (with swap counted, since swap hides history) and load per core, read from `/proc`. A seat runner
  asks before it claims; the answer travels with its heartbeat so the plane can show every seat's pressure.

  `PLANE_RUNNER_MIN_FREE_MB` (default 1500) and `PLANE_RUNNER_MAX_LOAD` (load per core, default 1.5).
  """

  def min_free_mb, do: String.to_integer(System.get_env("PLANE_RUNNER_MIN_FREE_MB", "1500"))
  def max_load, do: String.to_float(System.get_env("PLANE_RUNNER_MAX_LOAD", "1.5"))

  @doc "Read this machine now."
  def read do
    judge(
      File.read("/proc/meminfo") |> ok_or(""),
      File.read("/proc/loadavg") |> ok_or(""),
      System.schedulers_online() |> cores()
    )
  end

  @doc "The judgement, from the two files' text (pure; tests feed it)."
  def judge(meminfo, loadavg, cores) do
    kb = fn key ->
      Regex.run(~r/^#{key}:\s+(\d+) kB/m, meminfo)
      |> then(&(&1 && String.to_integer(List.last(&1))))
    end

    avail = kb.("MemAvailable")

    load1 =
      case String.split(loadavg) do
        [l | _] -> Float.parse(l) |> elem(0)
        _ -> nil
      end

    free_mb = avail && div(avail, 1024)
    per_core = load1 && cores > 0 && Float.round(load1 / cores, 2)

    why =
      cond do
        free_mb && free_mb < min_free_mb() ->
          "#{free_mb} MB of memory free (needs #{min_free_mb()})"

        per_core && per_core > max_load() ->
          "load #{per_core} per core (limit #{max_load()})"

        true ->
          nil
      end

    %{free_mb: free_mb, load_per_core: per_core, cores: cores, busy: why != nil, why: why}
  end

  defp cores(_) do
    case File.read("/proc/cpuinfo") do
      {:ok, c} -> max(1, length(Regex.scan(~r/^processor\s*:/m, c)))
      _ -> System.schedulers_online()
    end
  end

  defp ok_or({:ok, v}, _), do: v
  defp ok_or(_, d), do: d
end
