defmodule Plane.Threads.Event do
  @moduledoc "Append-only. Secrets are masked before the insert (`Plane.Mask`)."
  use Ecto.Schema

  schema "events" do
    field :thread_id, :string
    field :run_id, :integer
    field :seq, :integer
    field :type, :string
    field :data, :map, default: %{}
    field :request_id, :string
    field :at, :utc_datetime_usec
  end
end
