defmodule Plane.Records.Mirror do
  @moduledoc "Reads the three record doors on a clock (`PLANE_RECORDS=mirror`, every `PLANE_RECORDS_EVERY_S`, default 900)."
  use GenServer
  require Logger

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  def enabled?,
    do:
      (Application.get_env(:plane, :records) || System.get_env("PLANE_RECORDS")) in [
        "mirror",
        :mirror
      ]

  @impl true
  def init(:ok) do
    send(self(), :read)
    {:ok, %{}}
  end

  @impl true
  def handle_info(:read, s) do
    # The PR queue asks the forge for every repository; it may take minutes, and never blocks anything else.
    Task.start(fn ->
      for {source, :error, why} <- Plane.Records.read_all(),
          do: Logger.warning("plane records: #{source} unread: #{why}")
    end)

    Process.send_after(
      self(),
      :read,
      String.to_integer(System.get_env("PLANE_RECORDS_EVERY_S", "900")) * 1000
    )

    {:noreply, s}
  end
end
