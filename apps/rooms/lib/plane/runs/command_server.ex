defmodule Plane.Runs.CommandServer do
  @moduledoc """
  One live `command` run (plan 259 §5.1 `Run.Server`, `restart: :temporary`). It owns the OS process as a Port,
  writes its output as events, enforces the room's time limit, and sends one result to the job that started it.
  If the job dies, the process is stopped. A crash of this server is not restarted: the job sees it and the
  thread opens as `crash`.
  """
  use GenServer, restart: :temporary
  alias Plane.Threads

  @chunk 4096
  @cap 64 * 1024

  def start_link(args), do: GenServer.start_link(__MODULE__, args)

  @impl true
  def init(%{argv: [prog | rest], run: run, caller: caller} = a) do
    Process.flag(:trap_exit, true)

    case resolve(prog, a[:cd]) do
      nil -> {:stop, {:spawn_failed, "no executable #{inspect(prog)}"}}
      path -> start(%{a | argv: [path | rest]}, run, caller)
    end
  end

  defp start(a, run, caller) do
    ref = Process.monitor(caller)

    # A room in shadow runs behind walls: the system read-only, its shadow folders over the live ones.
    argv =
      if a[:shadow_binds], do: Plane.Shadow.wrap_command(a.argv, a.shadow_binds), else: a.argv

    {[exe | args], session_ref} =
      Plane.Runs.Process.wrap(argv, run.id, a[:memory_max] || "1G", a[:cpu_quota])

    port =
      Port.open({:spawn_executable, System.find_executable(exe) || exe}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: args,
        cd: a[:cd],
        env: Enum.map(a[:env] || %{}, fn {k, v} -> {to_charlist(k), to_charlist(v)} end)
      ])

    # A command that ends at once may close its port before we ask; its exit status is still in the mailbox.
    os_pid =
      case Port.info(port, :os_pid) do
        {:os_pid, p} -> p
        nil -> nil
      end

    run = Threads.note_run(run, os_pid: os_pid, session_ref: session_ref)
    timer = Process.send_after(self(), :timeout, a[:timeout_s] * 1000)

    {:ok,
     %{
       port: port,
       run: run,
       caller: caller,
       caller_ref: ref,
       timer: timer,
       buf: "",
       written: 0,
       truncated: false,
       tail: ""
     }}
  end

  # The program itself must exist before it is wrapped, or a wrapper's own "not found" would look like a crash.
  defp resolve(prog, cd) do
    cond do
      String.contains?(prog, "/") ->
        path = Path.expand(prog, cd || File.cwd!())
        if File.regular?(path) and executable?(path), do: path

      true ->
        System.find_executable(prog)
    end
  end

  defp executable?(path) do
    case File.stat(path) do
      {:ok, %{mode: mode}} -> Bitwise.band(mode, 0o111) != 0
      _ -> false
    end
  end

  @impl true
  def handle_info({port, {:data, data}}, %{port: port} = s) do
    s = %{s | buf: s.buf <> data, tail: tail(s.tail <> data)}
    {:noreply, flush(s, false)}
  end

  def handle_info({port, {:exit_status, code}}, %{port: port} = s) do
    s = flush(s, true)
    Process.cancel_timer(s.timer)
    reply(s, %{exit_code: code, reason: if(code == 0, do: nil, else: :crash), tail: s.tail})
    {:stop, :normal, s}
  end

  def handle_info(:timeout, s) do
    Plane.Runs.Process.stop(s.run.os_pid, s.run.session_ref)
    s = flush(s, true)
    reply(s, %{exit_code: nil, reason: :timeout, tail: s.tail})
    {:stop, :normal, s}
  end

  def handle_info({:DOWN, ref, :process, _, _}, %{caller_ref: ref} = s) do
    Plane.Runs.Process.stop(s.run.os_pid, s.run.session_ref)
    {:stop, :normal, s}
  end

  def handle_info({:EXIT, _, _}, s), do: {:noreply, s}

  defp reply(s, result), do: send(s.caller, {:run_result, s.run.id, result})

  defp tail(t) when byte_size(t) > 2000, do: binary_part(t, byte_size(t) - 2000, 2000)
  defp tail(t), do: t

  # Output becomes events in chunks, up to a cap per run; past the cap one event says it was cut.
  defp flush(%{buf: ""} = s, _final), do: s

  defp flush(s, final) do
    if byte_size(s.buf) >= @chunk or final do
      cond do
        s.written >= @cap and not s.truncated ->
          Threads.event(s.run.thread_id, s.run.id, "command.output_truncated", %{
            "after_bytes" => s.written
          })

          %{s | buf: "", truncated: true}

        s.written >= @cap ->
          %{s | buf: ""}

        true ->
          Threads.event(s.run.thread_id, s.run.id, "command.output", %{"text" => s.buf})
          %{s | written: s.written + byte_size(s.buf), buf: ""}
      end
    else
      s
    end
  end
end
