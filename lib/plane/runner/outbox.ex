defmodule Plane.Runner.Outbox do
  @moduledoc """
  The runner's reports, on disk until the plane has them (plan 259 §15.12: no run lost, none doubled). Each entry is
  one file, named so they sort in the order written; the sender delivers the oldest first and deletes a file only
  when the plane answered. A runner that restarts finds its files and sends them.
  """
  use GenServer
  require Logger

  def dir,
    do:
      System.get_env("PLANE_OUTBOX_DIR") || Path.join(Plane.Runner.Prepare.state_dir(), "outbox")

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Write one report to disk, and nudge the sender."
  def put(entry) do
    File.mkdir_p!(dir())

    name =
      "#{:os.system_time(:microsecond)}-#{System.unique_integer([:positive, :monotonic])}.json"

    tmp = Path.join(dir(), "." <> name)
    File.write!(tmp, Jason.encode!(entry))
    File.rename!(tmp, Path.join(dir(), name))
    if Process.whereis(__MODULE__), do: send(__MODULE__, :flush)
    :ok
  end

  def pending, do: files() |> length()

  def flush_now, do: GenServer.call(__MODULE__, :flush_now, 30_000)

  @impl true
  def init(:ok) do
    send(self(), :flush)
    {:ok, %{backoff: 1_000, timer: nil}}
  end

  @impl true
  def handle_info(:flush, s), do: {:noreply, flush(s)}

  @impl true
  def handle_call(:flush_now, _, s) do
    s = flush(s)
    {:reply, pending(), s}
  end

  defp flush(s) do
    if s.timer, do: Process.cancel_timer(s.timer)

    case deliver_all(files()) do
      :ok ->
        %{s | backoff: 1_000, timer: nil}

      :retry ->
        backoff = min(s.backoff * 2, 60_000)
        %{s | backoff: backoff, timer: Process.send_after(self(), :flush, s.backoff)}
    end
  end

  defp deliver_all([]), do: :ok

  defp deliver_all([f | rest]) do
    path = Path.join(dir(), f)

    case File.read(path) do
      {:ok, body} ->
        case Plane.Runner.Link.Http.deliver(Jason.decode!(body)) do
          :ok ->
            File.rm(path)
            deliver_all(rest)

          :drop ->
            Logger.warning("plane runner: the plane refused report #{f}; it is kept aside")
            File.rename(path, path <> ".refused")
            deliver_all(rest)

          {:error, _} ->
            :retry
        end

      _ ->
        deliver_all(rest)
    end
  end

  defp files do
    case File.ls(dir()) do
      {:ok, names} ->
        names
        |> Enum.filter(&String.ends_with?(&1, ".json"))
        |> Enum.reject(&String.starts_with?(&1, "."))
        |> Enum.sort()

      _ ->
        []
    end
  end
end
