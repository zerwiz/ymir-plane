defmodule Plane.SeatStatus do
  @moduledoc """
  What each seat's runner last said: when, its live runs, and its pressure (busy or not, and why). Transient by
  design: it is re-said every few seconds, so a restart loses nothing that matters (plan 392 rule 1 binds what must
  not be lost; this is not that).
  """
  use Agent

  def start_link(_), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  def put(seat, info) when is_binary(seat) do
    if Process.whereis(__MODULE__),
      do:
        Agent.update(__MODULE__, &Map.put(&1, seat, Map.put(info, "seen_at", DateTime.utc_now()))),
      else: :ok
  end

  def all, do: if(Process.whereis(__MODULE__), do: Agent.get(__MODULE__, & &1), else: %{})
end
