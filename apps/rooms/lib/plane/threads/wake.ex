defmodule Plane.Threads.Wake do
  @moduledoc "A thread asks to be re-prompted later."
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]
  schema "wakes" do
    field :thread_id, :string
    field :due_at, :utc_datetime_usec
    field :prompt, :string
    field :fired_at, :utc_datetime_usec
    timestamps()
  end
end
