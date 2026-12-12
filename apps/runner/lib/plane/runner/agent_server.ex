defmodule Plane.Runner.AgentServer do
  @moduledoc """
  One live agent run on this seat (plan 259 §5.1, §6). It starts the harness inside the sandbox and the run's
  scope, sends the prompt, turns the harness's output into events, and when the agent settles (or the process
  dies, or the clock runs out) works out the run's result:

    * the harness died before the agent settled          → `crash`
    * the room's time limit passed                         → `timeout`
    * the provider refused (limit / down)                  → `lane_limit` / `lane_down`
    * settled, and the agent said `fail`                   → `agent_reported`
    * settled, and the agent said nothing                  → `no_verdict`
    * settled, `done`, and a writer's proof does not hold  → `proof_failed`
    * settled, `done`, every proof holds                   → proven
  """
  use GenServer, restart: :temporary
  alias Plane.Proofs

  @grace_ms 3_000

  def start_link(args), do: GenServer.start_link(__MODULE__, args)

  @impl true
  def init(a) do
    Process.flag(:trap_exit, true)
    ref = Process.monitor(a.caller)
    [exe | args] = a.argv

    case System.find_executable(exe) || (File.regular?(exe) && exe) do
      x when x in [nil, false] ->
        {:stop, {:spawn_failed, "no executable #{inspect(exe)}"}}

      path ->
        port =
          Port.open({:spawn_executable, path}, [
            :binary,
            :exit_status,
            :stderr_to_stdout,
            args: args,
            cd: a.cd,
            env: Enum.map(a.env, fn {k, v} -> {to_charlist(k), to_charlist(v)} end)
          ])

        os_pid =
          case Port.info(port, :os_pid) do
            {:os_pid, p} -> p
            nil -> nil
          end

        run = %{a.run | os_pid: os_pid}
        # The operator's stop reaches the run by its id (plan 259 C13).
        Registry.register(Plane.Runner.Live, run.id, nil)
        a.link.note(run.id, %{"os_pid" => os_pid, "session_ref" => a.session_ref})
        Plane.Runner.Loop.mark(run.id, os_pid, a.session_ref)
        Port.command(port, a.opening)
        timer = Process.send_after(self(), :timeout, a.timeout_s * 1000)

        {:ok,
         Map.merge(a, %{
           port: port,
           run: run,
           caller_ref: ref,
           timer: timer,
           buf: "",
           hst: a.harness.init_state(),
           tool_texts: [],
           error: nil,
           tokens: {0, 0},
           done: false,
           seq: 0
         })}
    end
  end

  @impl true
  def handle_info({port, {:data, data}}, %{port: port} = s) do
    {lines, rest} = split(s.buf <> data)
    s = Enum.reduce(lines, %{s | buf: rest}, &line/2)
    {:noreply, s}
  end

  def handle_info({port, {:exit_status, code}}, %{port: port} = s) do
    # The harness ended before the agent settled: a crash, whatever its code.
    finish(s, %{
      verdict: :failed,
      reason: :crash,
      exit_code: code,
      detail: "the harness exited with code #{code} before the agent settled"
    })
  end

  def handle_info(:timeout, s) do
    stop_tree(s)
    finish(s, %{verdict: :failed, reason: :timeout, exit_code: nil})
  end

  def handle_info(:settled_close, s), do: settle(s)

  def handle_info({:DOWN, ref, :process, _, _}, %{caller_ref: ref} = s) do
    stop_tree(s)
    {:stop, :normal, s}
  end

  def handle_info(_, s), do: {:noreply, s}

  @impl true
  def handle_cast({:steer, text, message_id}, %{done: false} = s) do
    if function_exported?(s.harness, :steer_line, 1) do
      Port.command(s.port, s.harness.steer_line(text))

      s.link.event(
        s.run.thread_id,
        s.run.id,
        "steer.delivered",
        %{"message" => message_id, "summary" => "steered: " <> String.slice(text, 0, 140)},
        "r#{s.run.id}-steer-#{message_id}"
      )
    end

    {:noreply, s}
  end

  def handle_cast({:steer, _, _}, s), do: {:noreply, s}

  def handle_cast({:stop, kind}, s) do
    stop_tree(s)

    finish(s, %{
      verdict: :failed,
      reason: if(kind == "interrupt", do: :interrupted, else: :stopped),
      exit_code: nil
    })
  end

  # ── output ──

  defp split(buf) do
    parts = String.split(buf, "\n")

    {Enum.drop(parts, -1)
     |> Enum.map(&String.trim_trailing(&1, "\r"))
     |> Enum.reject(&(&1 == "")), List.last(parts)}
  end

  defp line(_l, %{done: true} = s), do: s

  defp line(l, s) do
    {events, signals, hst} = s.harness.decode(l, s.hst)
    s = %{s | hst: hst}

    s =
      Enum.reduce(events, s, fn {type, data}, s ->
        s = %{s | seq: s.seq + 1}

        s.link.event(
          s.run.thread_id,
          s.run.id,
          type,
          Plane.Runner.Secrets.mask(data, s[:masks] || []),
          "r#{s.run.id}-#{s.seq}"
        )

        if type == "tool.result",
          do: %{s | tool_texts: Enum.take([data["text"] || "" | s.tool_texts], 200)},
          else: s
      end)

    Enum.reduce(signals, s, fn
      {:usage, i, o}, s ->
        %{s | tokens: {i, o}}

      {:error, kind, text}, s ->
        %{s | error: {kind, text}}

      :settled, s ->
        # Let the harness close on its own (stdin closed), then judge.
        send(self(), :settled_close)
        s
    end)
  end

  # ── the end ──

  defp settle(%{done: true} = s), do: {:noreply, s}

  defp settle(s) do
    Process.cancel_timer(s.timer)
    safe_close(s.port)
    Process.sleep(Application.get_env(:plane, :settle_grace_ms, @grace_ms))
    stop_tree(s)
    finish(s, judge(s))
  end

  defp judge(s) do
    verdict = read_verdict(s.run_dir)

    cond do
      # The agent's own failure is the truest word about the work, even when the provider failed after it.
      verdict != nil and elem(verdict, 0) == "fail" ->
        %{verdict: :failed, reason: :agent_reported, detail: elem(verdict, 1)}

      match?({k, _} when k in [:limit, :overload, :credit], s.error) ->
        {k, text} = s.error

        %{
          verdict: :failed,
          reason: :lane_limit,
          detail: text,
          limit_kind: k,
          reset_s: Plane.Limits.reset_in(text)
        }

      match?({:down, _}, s.error) ->
        %{verdict: :failed, reason: :lane_down, detail: elem(s.error, 1)}

      verdict == nil and read_ask(s.run_dir) != nil ->
        %{verdict: :waiting, reason: :asked, ask: read_ask(s.run_dir)}

      verdict == nil ->
        %{verdict: :failed, reason: :no_verdict}

      elem(verdict, 0) == "fail" ->
        %{verdict: :failed, reason: :agent_reported, detail: elem(verdict, 1)}

      true ->
        proofs =
          Proofs.check(s.writer_def, s.record_before, s.tool_texts, %{shadow: s[:shadow]}) ++
            landed(s)

        for {name, ok, detail} <- proofs,
            do:
              s.link.event(
                s.run.thread_id,
                s.run.id,
                "proof.result",
                %{
                  "name" => name,
                  "ok" => ok,
                  "detail" => detail,
                  "summary" => "#{name}: #{if ok, do: "holds", else: "FAILS"}"
                },
                "r#{s.run.id}-proof-#{name}"
              )

        case Enum.find(proofs, fn {_, ok, _} -> not ok end) do
          nil ->
            %{verdict: :proven, summary: "Done: " <> (elem(verdict, 1) || "")}

          {name, _, detail} ->
            %{verdict: :failed, reason: :proof_failed, detail: "#{name} (#{detail})"}
        end
    end
    |> Map.put(:exit_code, 0)
  end

  # Work in a worktree is done only when it has landed (plan 410): the plane's own proof, on the artifact.
  defp landed(%{worktree: wt} = s) when is_binary(wt) do
    case Plane.Runner.Landed.check(wt) do
      {:ok, info} ->
        s.link.event(
          s.run.thread_id,
          s.run.id,
          "landed",
          Map.put(info, "summary", landed_line(info)),
          "r#{s.run.id}-landed"
        )

        [{"landed", true, landed_line(info)}]

      {:owed, what, detail} ->
        s.link.event(
          s.run.thread_id,
          s.run.id,
          "landed",
          %{"owed" => what, "detail" => detail, "summary" => "owed: #{what} — #{detail}"},
          "r#{s.run.id}-landed"
        )

        [{"landed", false, "owed: #{what} — #{detail}"}]
    end
  end

  defp landed(_), do: []

  defp landed_line(%{"state" => "nothing"}), do: "nothing changed; nothing to land"
  defp landed_line(%{"pr_url" => url, "pr_state" => st}), do: "landed in #{url} (#{st})"
  defp landed_line(_), do: "landed"

  # What the agent asked him with bilskirnir-run ask | plan | secret (plan 259 §15.11 rows 9, 10).
  defp read_ask(dir) do
    rd = fn f ->
      case File.read(Path.join(dir, f)),
        do: (
          {:ok, v} -> v
          _ -> nil
        )
    end

    case rd.("ask.kind") do
      "question" ->
        %{
          "kind" => "question",
          "text" => rd.("ask.text"),
          "options" => String.split(rd.("ask.options") || "", "\n", trim: true)
        }

      "plan" ->
        %{"kind" => "plan", "text" => rd.("ask.text")}

      "secret" ->
        %{
          "kind" => "secret",
          "name" => rd.("ask.name"),
          "file" => rd.("ask.file"),
          "why" => rd.("ask.text")
        }

      _ ->
        nil
    end
  end

  defp read_verdict(dir) do
    case File.read(Path.join(dir, "verdict")) do
      {:ok, body} ->
        case String.split(body, "\n", parts: 2) do
          [verb, text] when verb in ["done", "fail"] -> {verb, String.trim(text)}
          [verb] when verb in ["done", "fail"] -> {verb, ""}
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp finish(s, result) do
    {i, o} = s.tokens
    s.link.note(s.run.id, %{"tokens_in" => i, "tokens_out" => o})
    send(s.caller, {:run_result, s.run.id, result})
    {:stop, :normal, %{s | done: true}}
  end

  defp safe_close(port) do
    Port.close(port)
  rescue
    _ -> :ok
  end

  defp stop_tree(s), do: Plane.Runs.Process.stop(s.run.os_pid, s.session_ref)
end
