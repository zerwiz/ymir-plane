defmodule Plane.Threads.Thread do
  @moduledoc """
  One firing of a room, or one conversation. States (plan 259 §4.4):

    * `queued`   — made, waiting for its run to start (or for a retry's delay)
    * `running`  — a run is live
    * `waiting`  — asked to be woken later
    * `open`     — ended without proven success; `reason` says why. It needs the operator.
    * `archived` — proven done, or dismissed by the operator (`dismissed_by` says who)
  """
  use Ecto.Schema

  @states ~w(queued running waiting paused open archived)
  @active ~w(queued running waiting)
  def states, do: @states
  def active_states, do: @active

  @primary_key {:id, :string, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]
  schema "threads" do
    field :room_id, :string
    field :parent_id, :string
    field :title, :string
    field :scheduled_for, :utc_datetime_usec
    field :trigger, :string
    field :state, :string
    field :reason, :string
    field :verdict, :string
    field :missed, {:array, :utc_datetime_usec}, default: []
    field :definition_hash, :string
    field :project_id, :string
    field :seat, :string
    field :event_seq, :integer, default: 0
    field :archived_at, :utc_datetime_usec
    field :dismissed_by, :string
    field :dismissed_at, :utc_datetime_usec
    field :not_before, :utc_datetime_usec
    field :model, :string
    field :lanes, {:array, :string}, default: []
    field :effort, :string
    field :mode, :string
    field :purpose, :string
    field :pinned, :boolean, default: false
    field :hidden, :boolean, default: false
    field :session_ref, :string
    field :branch, :string
    field :worktree, :string
    field :pr_repo, :string
    field :pr_number, :integer
    field :pr_url, :string
    field :owed, :string
    field :decision_id, :string
    field :lane, :string
    field :limit_wait_s, :integer, default: 0
    field :held, :boolean, default: false
    field :secrets, {:array, :map}, default: []
    timestamps()
  end

  @doc "A new thread id: `thr_` and ten base-32 characters."
  def new_id do
    "thr_" <>
      (:crypto.strong_rand_bytes(7)
       |> Base.encode32(case: :lower, padding: false)
       |> binary_part(0, 10))
  end
end
