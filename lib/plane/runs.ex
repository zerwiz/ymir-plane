defmodule Plane.Runs do
  @moduledoc """
  Executes one run of a thread and waits for its result. A `command` room runs a program and is proven by its
  exit code. An `agent` room needs a lane (phase 2); until one exists its thread opens as `not_supported`.
  """
  alias Plane.Rooms.Definition
  alias Plane.Threads.{Run, Thread}

  @spec execute(Definition.t(), Thread.t(), Run.t()) :: map()
  def execute(%Definition{kind: "command"} = d, %Thread{} = t, %Run{} = run) do
    args = %{
      argv: d.command,
      run: run,
      caller: self(),
      cd: workdir(d),
      timeout_s: d.timeout_s,
      memory_max: d.memory_max,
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
  end

  def execute(%Definition{kind: "agent"} = d, %Thread{} = t, %Run{} = run) do
    alias Plane.Runner.{Prepare, Sandbox}

    case Plane.Lanes.choose(d.lanes, d.model) do
      {:error, reason, why} ->
        Plane.Threads.event(t.id, run.id, "lane.refused", %{"summary" => why})

        %{
          verdict: :failed,
          reason: if(reason == :model_refused, do: :lane_down, else: reason),
          detail: why
        }

      {:ok, lane} ->
        run =
          Plane.Threads.note_run(run, lane: lane.lane, harness: lane.harness, model: lane.model)

        run_dir = Prepare.run_folder(run.id, d)
        {work, note} = Prepare.workspace(t.id, d, run_dir)
        record_before = Plane.Runner.Proofs.snapshot(d.writer_def)

        ctx = %{
          model: lane.model,
          workdir: work,
          run_dir: run_dir,
          prompt: Prepare.prompt(d),
          system_append: Prepare.system_append(t.id),
          skills: Enum.map(d.skills, &Path.join([run_dir, "skills", &1])),
          session_dir: nil,
          context_files: d.context_files
        }

        rw =
          [run_dir, work] ++
            Prepare.git_dirs(work) ++
            Prepare.harness_state_dirs(lane.harness) ++ Enum.map(d.paths, &Plane.Home.expand/1)

        {walled, walls} = Sandbox.wrap(lane.module.argv(ctx), %{rw: rw, ro: []})
        {argv, session_ref} = Plane.Runs.Process.wrap(walled, run.id, d.memory_max)

        Plane.Threads.event(t.id, run.id, "run.prepared", %{
          "summary" => "lane #{lane.lane}, model #{lane.model}, walls #{walls}",
          "lane" => lane.lane,
          "model" => lane.model,
          "walls" => walls,
          "workspace" => note
        })

        args = %{
          argv: argv,
          session_ref: session_ref,
          opening: lane.module.opening(ctx),
          harness: lane.module,
          run: run,
          run_dir: run_dir,
          caller: self(),
          cd: work,
          timeout_s: d.timeout_s,
          writer_def: d.writer_def,
          record_before: record_before,
          env: %{
            "PATH" => Prepare.path_env(run_dir),
            "PLANE_RUN_DIR" => run_dir,
            "PLANE_THREAD_ID" => t.id,
            "PLANE_ROOM_ID" => d.id,
            "PLANE_RUN_ID" => Integer.to_string(run.id)
          }
        }

        case DynamicSupervisor.start_child(
               Plane.Runs.Supervisor,
               {Plane.Runner.AgentServer, args}
             ) do
          {:ok, pid} ->
            await(pid, run.id, d.timeout_s)

          {:error, {:spawn_failed, why}} ->
            %{verdict: :failed, reason: :spawn_failed, detail: why}

          {:error, other} ->
            %{verdict: :failed, reason: :spawn_failed, detail: inspect(other)}
        end
        |> agent_verdict()
    end
  end

  def execute(%Definition{kind: kind}, _t, _run) do
    %{verdict: :failed, reason: :not_supported, detail: "no lane for #{kind} rooms on this plane"}
  end

  defp agent_verdict(%{verdict: _} = r), do: r
  defp agent_verdict(r), do: Map.put(r, :verdict, :failed)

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
