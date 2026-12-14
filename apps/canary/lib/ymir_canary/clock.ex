defmodule YmirCanary.Clock do
  @moduledoc """
  Runs a cycle every interval. A (re)start waits for the hourly slot unless the last verdict is older than one
  interval (P-0083). Cycles never overlap, and a crashed one does not stop the clock.
  """
  use GenServer

  def start_link(cfg), do: GenServer.start_link(__MODULE__, cfg, name: __MODULE__)

  @impl true
  def init(cfg) do
    wait = first_wait(cfg)
    if wait > 0, do: IO.puts("canary: the last verdict is fresh; the next round is in #{div(wait, 1000)}s")
    Process.send_after(self(), :tick, wait)
    {:ok, %{cfg: cfg, running: nil}}
  end

  @doc "How long a start waits before its first cycle, from the last verdict's time."
  def first_wait(cfg, now \\ DateTime.utc_now()) do
    with {:ok, text} <- File.read(Path.join(cfg.state, "canary/latest.json")),
         {:ok, %{"at" => at}} <- JSON.decode(text),
         {:ok, then_, _} <- DateTime.from_iso8601(at),
         age when age >= 0 <- DateTime.diff(now, then_, :millisecond) do
      max(cfg.interval_ms - age, 0)
    else
      _ -> 0
    end
  end

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, state.cfg.interval_ms)

    if state.running do
      IO.puts("canary: the last cycle is still running; this tick is skipped")
      {:noreply, state}
    else
      cfg = state.cfg
      task = Task.Supervisor.async_nolink(YmirCanary.Checks, fn -> YmirCanary.Cycle.run(cfg) end)
      {:noreply, %{state | running: task.ref}}
    end
  end

  def handle_info({ref, result}, %{running: ref} = state) do
    Process.demonitor(ref, [:flush])
    IO.puts(YmirCanary.report(result))
    {:noreply, %{state | running: nil}}
  end

  def handle_info({:DOWN, ref, _, _, reason}, %{running: ref} = state) do
    IO.puts(:stderr, "canary: the cycle crashed: #{inspect(reason)}")
    {:noreply, %{state | running: nil}}
  end

  def handle_info(_, state), do: {:noreply, state}
end
