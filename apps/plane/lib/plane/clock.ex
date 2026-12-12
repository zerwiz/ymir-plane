defmodule Plane.Clock do
  @moduledoc "When the plane started, for `/health`."
  @key {__MODULE__, :started_at}

  def mark_started, do: :persistent_term.put(@key, DateTime.utc_now())
  def started_at, do: :persistent_term.get(@key, nil)
end
