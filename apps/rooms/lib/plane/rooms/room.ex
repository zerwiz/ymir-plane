defmodule Plane.Rooms.Room do
  @moduledoc "A room's runtime state. Its definition lives in the home; `definition` is the loader's last good read."
  use Ecto.Schema

  @primary_key {:id, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]
  schema "rooms" do
    field :title, :string
    field :kind, :string
    field :definition_hash, :string
    field :definition, :map
    field :project_id, :string
    field :seat, :string
    field :paused, :boolean, default: false
    field :pause_reason, :string
    field :consecutive_failures, :integer, default: 0
    field :next_due_at, :utc_datetime_usec
    field :last_success_at, :utc_datetime_usec
    field :removed_at, :utc_datetime_usec
    timestamps()
  end
end
