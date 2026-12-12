defmodule Plane.Rooms.Writer do
  @moduledoc "One record has one writer, and one writer belongs to one room (plan 259 §4.2)."
  use Ecto.Schema

  @primary_key {:id, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]
  schema "writers" do
    field :record_key, :string
    field :room_id, :string
    timestamps()
  end
end
