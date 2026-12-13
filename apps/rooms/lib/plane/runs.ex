defmodule Plane.Runs do
  @moduledoc """
  Executes one run of a thread and waits for its result. A `command` room runs a program and is proven by its
  exit code. An `agent` room needs a lane (phase 2); until one exists its thread opens as `not_supported`.
  """
  alias Plane.Rooms.Definition
  alias Plane.Threads.{Run, Thread}

  @spec execute(Definition.t(), Thread.t(), Run.t()) :: map()
  def execute(%Definition{kind: "command", shadow: %{}} = d, %Thread{} = t, %Run{} = run) do
    case Plane.Shadow.walled?(d) && Plane.Shadow.wall_check() do
      {:error, why} ->
        %{
          verdict: :failed,
          reason: :shadow_unwalled,
          detail: why <> "; a shadow run never runs unwalled"
        }

      _ ->
        case Plane.Shadow.prepare(d, run.id) do
          {:ok, binds} ->
            Plane.Threads.event(t.id, run.id, "shadow", Plane.Shadow.note(d, binds))
            command(d, t, run, walls(binds))

          {:error, why} ->
            %{verdict: :failed, reason: :shadow_unwalled, detail: why}
        end
    end
  end

  def execute(%Definition{kind: "command"} = d, %Thread{} = t, %Run{} = run),
    do: command(d, t, run, nil)

  def execute(%Definition{kind: kind}, _t, _run) do
    %{
      verdict: :failed,
      reason: :not_supported,
      detail: "a #{kind} room runs on its seat runner, not as a plane job"
    }
  end

  # A room with mounts is walled or refused above. A room with none needs no walls: it takes them on a seat that
  # can build them, and runs plainly where it cannot (an empty list would still be wrapped, and crash).
  defp walls([]), do: if(Plane.Shadow.can_wall?(), do: [])
  defp walls(binds), do: binds

  defp command(d, t, run, binds) do
    # Taken after the shadow is seeded: a shadow room's record is its shadow file.
    before = Plane.Proofs.snapshot(d.writer_def)

    args = %{
      shadow_binds: binds,
      argv: d.command,
      run: run,
      caller: self(),
      cd: workdir(d),
      timeout_s: d.timeout_s,
      memory_max: d.memory_max,
      cpu_quota: d.cpu_quota,
      env: %{
        "PLANE_THREAD_ID" => t.id,
        "PLANE_ROOM_ID" => d.id,
        "PLANE_RUN_ID" => Integer.to_string(run.id),
        "PLANE_SCHEDULED_FOR" => (t.scheduled_for && DateTime.to_iso8601(t.scheduled_for)) || ""
      }
    }

    case DynamicSupervisor.start_child(Plane.Runs.Supervisor, {Plane.Runs.CommandServer, args}) do
      {:ok, pid} -> await(pid, run.id, d.timeout_s)
      {:error, {:spawn_failed, why}} -> %{verdict: :failed, reason: :spawn_failed, detail: why}
      {:error, other} -> %{verdict: :failed, reason: :spawn_failed, detail: inspect(other)}
    end
    |> command_verdict()
    |> proven(d, t, run, before, binds)
  end

  # A command room with a writer is proven like an agent room: exit 0 is not enough, every proof must hold.
  defp proven(
         %{verdict: :proven} = r,
         %Definition{writer_def: %{} = w} = d,
         t,
         run,
         before,
         binds
       ) do
    ctx = %{
      shadow:
        d.shadow &&
          %{mounts: length(Plane.Shadow.mounts_of(d)), bound: length(binds || [])}
    }

    proofs = Plane.Proofs.check(w, before, [r[:tail] || ""], ctx)

    for {name, ok, detail} <- proofs do
      Plane.Threads.event(t.id, run.id, "proof.result", %{
        "name" => name,
        "ok" => ok,
        "detail" => detail,
        "summary" => "#{name}: #{if ok, do: "holds", else: "FAILS"}"
      })
    end

    case Enum.find(proofs, fn {_, ok, _} -> not ok end) do
      nil ->
        r

      {name, _, detail} ->
        %{r | verdict: :failed}
        |> Map.merge(%{reason: :proof_failed, detail: "#{name} (#{detail})"})
    end
  end

  defp proven(r, _d, _t, _run, _before, _binds), do: r

  defp await(pid, run_id, timeout_s) do
    ref = Process.monitor(pid)

    receive do
      {:run_result, ^run_id, result} ->
        Process.demonitor(ref, [:flush])
        result

      {:DOWN, ^ref, :process, _, reason} ->
        # The server may have sent its result just before it stopped.
        receive do
          {:run_result, ^run_id, result} -> result
        after
          0 ->
            %{
              reason: :crash,
              exit_code: nil,
              detail: "the run's server stopped: #{inspect(reason)}"
            }
        end
    after
      (timeout_s + 60) * 1000 ->
        %{reason: :timeout, exit_code: nil}
    end
  end

  defp command_verdict(%{verdict: _} = r), do: r

  defp command_verdict(%{exit_code: 0} = r),
    do: Map.merge(r, %{verdict: :proven, summary: "Exit 0."})

  defp command_verdict(r), do: Map.put(r, :verdict, :failed)

  defp workdir(%Definition{workdir: w}) when is_binary(w) and w != "", do: Plane.Home.expand(w)
  defp workdir(%Definition{dir: dir}) when is_binary(dir), do: dir
  defp workdir(_), do: System.tmp_dir!()
end
