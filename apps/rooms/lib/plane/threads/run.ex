defmodule Plane.Threads.Run do
  @moduledoc "One attempt inside a thread. A retry or a lane change is a new run in the same thread."
  use Ecto.Schema

  @timestamps_opts [type: :utc_datetime_usec]
  schema "runs" do
    field :thread_id, :string
    field :attempt, :integer
    field :lane, :string
    field :harness, :string
    field :model, :string
    field :os_pid, :integer
    field :session_ref, :string
    field :started_at, :utc_datetime_usec
    field :ended_at, :utc_datetime_usec
    field :exit_code, :integer
    field :outcome, :string
    field :tokens_in, :integer
    field :tokens_out, :integer
    field :executor, :string
    field :heartbeat_at, :utc_datetime_usec
    field :message_id, :string
    field :stop_request, :string
    timestamps()
  end
end
