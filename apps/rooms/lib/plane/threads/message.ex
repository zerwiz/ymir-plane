defmodule Plane.Threads.Message do
  @moduledoc "One message in a thread's turn queue: `queued` → `sending` → `sent` (or `cancelled`)."
  use Ecto.Schema

  @primary_key {:id, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]
  schema "messages" do
    field :thread_id, :string
    field :text, :string
    field :pasted, {:array, :string}, default: []
    field :mode, :string, default: "queue"
    field :state, :string, default: "queued"
    field :by, :string
    field :from_thread, :string
    field :request_id, :string
    field :sent_at, :utc_datetime_usec
    field :priority, :integer, default: 0
    field :attachments, {:array, :map}, default: []
    timestamps()
  end

  def new_id,
    do:
      "msg_" <>
        (:crypto.strong_rand_bytes(7)
         |> Base.encode32(case: :lower, padding: false)
         |> binary_part(0, 10))
end
