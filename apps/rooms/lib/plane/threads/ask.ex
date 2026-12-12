defmodule Plane.Threads.Ask do
  @moduledoc "One thing an agent asked him: a `question` with options, a `plan` to approve, or a `secret` by name."
  use Ecto.Schema

  @primary_key {:id, :string, autogenerate: false}
  schema "asks" do
    field :thread_id, :string
    field :run_id, :integer
    field :kind, :string
    field :text, :string
    field :options, {:array, :map}, default: []
    field :name, :string
    field :file, :string
    field :why, :string
    field :state, :string, default: "waiting"
    field :answer, :string
    field :answered_by, :string
    field :asked_at, :utc_datetime_usec
    field :answered_at, :utc_datetime_usec
  end

  def new_id(kind) do
    prefix = %{"question" => "q_", "plan" => "plan_", "secret" => "sec_"}[kind]

    prefix <>
      (:crypto.strong_rand_bytes(6)
       |> Base.encode32(case: :lower, padding: false)
       |> binary_part(0, 8))
  end
end
