defmodule Plane.Runner.Loop do
  @moduledoc """
  The runner's heartbeat: every couple of seconds, while it has free slots, it claims work for its seat and runs each
  order in its own task. At start it names the runs it held before a restart (`<state>/runner/live/<run id>`), so the
  plane opens their threads as `plane_restart`, and stops what those runs left running.
  """
  use GenServer
  require Logger
  alias Plane.Runner

  @every_ms 2_000

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  def poke, do: if(Process.whereis(__MODULE__), do: send(__MODULE__, :tick))

  def live_dir, do: Path.join([Runner.Prepare.state_dir(), "runner", "live"])

  @impl true
  def init(:ok) do
    File.mkdir_p!(live_dir())
    recover()
    send(self(), :tick)
    {:ok, %{tasks: %{}}}
  end

  defp recover do
    left =
      for f <- File.ls!(live_dir()), {id, ""} <- [Integer.parse(f)] do
        info = File.read!(Path.join(live_dir(), f)) |> Jason.decode!()
        Plane.Runs.Process.stop(info["os_pid"], info["session_ref"])
        File.rm(Path.join(live_dir(), f))
        id
      end

    if left != [] do
      Logger.warning(
        "plane runner: #{length(left)} run(s) were cut by a restart; the plane opens them as plane_restart"
      )

      Runner.link().recover(left)
    end
  end

  @impl true
  def handle_info(:tick, s) do
    s = claim(s)
    heartbeat(s)

    Process.send_after(
      self(),
      :tick,
      String.to_integer(System.get_env("PLANE_RUNNER_TICK_MS", "#{@every_ms}"))
    )

    {:noreply, s}
  end

  def handle_info({ref, _result}, s) when is_reference(ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, done(s, ref)}
  end

  def handle_info({:DOWN, ref, :process, _, reason}, s) do
    if reason != :normal, do: Logger.error("plane runner: a run task died: #{inspect(reason)}")
    {:noreply, done(s, ref)}
  end

  defp done(s, ref) do
    {run_id, tasks} = Map.pop(s.tasks, ref)
    if run_id, do: File.rm(Path.join(live_dir(), Integer.to_string(run_id)))
    %{s | tasks: tasks}
  end

  defp claim(s) do
    free = Runner.slots() - map_size(s.tasks)
    pressure = Plane.Pressure.read()
    s = say_pressure(s, pressure)

    if free > 0 and not pressure.busy do
      orders =
        try do
          Runner.link().claim(Runner.seat(), free)
        rescue
          e ->
            Logger.error("plane runner: claim failed: #{Exception.message(e)}")
            []
        end

      Enum.reduce(orders, s, fn order, s ->
        run_id = order["run"]["id"]

        File.write!(
          Path.join(live_dir(), Integer.to_string(run_id)),
          Jason.encode!(%{"thread" => order["thread"]["id"]})
        )

        task =
          Task.Supervisor.async_nolink(Plane.Runner.Tasks, fn ->
            Runner.Exec.run(order, Runner.link())
          end)

        %{s | tasks: Map.put(s.tasks, task.ref, run_id)}
      end)
    else
      s
    end
  end

  defp heartbeat(s) do
    s.tasks
    |> Map.values()
    |> Runner.link().heartbeat(Map.put(s[:pressure] || %{}, :seat, Runner.seat()))
    |> deliver_stops()
  end

  @doc "The operator asked these runs to stop or be interrupted: tell each live run on this seat."
  def deliver_stops(stops) when is_list(stops) do
    for %{"run_id" => id, "kind" => kind} = s <- stops,
        [{pid, _}] <- [Registry.lookup(Plane.Runner.Live, id)] do
      if kind == "steer",
        do: GenServer.cast(pid, {:steer, s["text"], s["message_id"]}),
        else: GenServer.cast(pid, {:stop, kind})
    end

    :ok
  end

  def deliver_stops(_), do: :ok

  # Busy is said once when it starts and once when it ends, never every tick (plan 404: a failure rings once).
  defp say_pressure(s, p) do
    was = get_in(s, [:pressure, :busy])

    if p.busy and was != true,
      do:
        Logger.warning(
          "plane runner: this seat is busy (#{p.why}); it claims nothing until it is not"
        )

    if not p.busy and was == true,
      do: Logger.info("plane runner: this seat has room again; claiming")

    Map.put(s, :pressure, p)
  end

  @doc "Record what a live run must stop at the next start (its process and scope)."
  def mark(run_id, os_pid, session_ref) do
    path = Path.join(live_dir(), Integer.to_string(run_id))

    if File.exists?(path) do
      info = File.read!(path) |> Jason.decode!()

      File.write!(
        path,
        Jason.encode!(Map.merge(info, %{"os_pid" => os_pid, "session_ref" => session_ref}))
      )
    end
  end
end
