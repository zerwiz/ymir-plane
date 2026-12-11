defmodule YmirCanary.Clock do
  @moduledoc "Runs a cycle at start and every interval. Cycles never overlap, and a crashed one does not stop the clock."
  use GenServer

  def start_link(cfg), do: GenServer.start_link(__MODULE__, cfg, name: __MODULE__)

  @impl true
  def init(cfg) do
    send(self(), :tick)
    {:ok, %{cfg: cfg, running: nil}}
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
