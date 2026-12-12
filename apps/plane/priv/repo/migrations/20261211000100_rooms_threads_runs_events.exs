defmodule Plane.Repo.Migrations.RoomsThreadsRunsEvents do
  use Ecto.Migration

  # Plan 259 §4.3. The definitions stay in files in the home; these tables hold what happened.
  def change do
    create table(:rooms, primary_key: false) do
      add :id, :string, primary_key: true
      add :title, :string
      add :kind, :string, null: false
      add :definition_hash, :string, null: false
      add :definition, :map, null: false, default: %{}
      add :project_id, :string
      add :seat, :string
      add :paused, :boolean, null: false, default: false
      add :pause_reason, :text
      add :consecutive_failures, :integer, null: false, default: 0
      add :next_due_at, :utc_datetime_usec
      add :last_success_at, :utc_datetime_usec
      add :removed_at, :utc_datetime_usec
      timestamps()
    end

    create table(:writers, primary_key: false) do
      add :id, :string, primary_key: true
      add :record_key, :text, null: false
      add :room_id, references(:rooms, type: :string, on_delete: :nilify_all)
      timestamps()
    end

    create unique_index(:writers, [:record_key])
    create unique_index(:writers, [:room_id])

    create table(:threads, primary_key: false) do
      add :id, :string, primary_key: true
      add :room_id, references(:rooms, type: :string, on_delete: :restrict)
      add :parent_id, references(:threads, type: :string, on_delete: :nilify_all)
      add :title, :text
      add :scheduled_for, :utc_datetime_usec
      add :trigger, :string, null: false
      add :state, :string, null: false
      add :reason, :string
      add :verdict, :text
      add :missed, {:array, :utc_datetime_usec}, null: false, default: []
      add :definition_hash, :string
      add :project_id, :string
      add :seat, :string
      add :event_seq, :integer, null: false, default: 0
      add :archived_at, :utc_datetime_usec
      add :dismissed_by, :string
      add :dismissed_at, :utc_datetime_usec
      timestamps()
    end

    # A slot cannot run twice.
    create unique_index(:threads, [:room_id, :scheduled_for])
    create index(:threads, [:state])
    create index(:threads, [:room_id, :inserted_at])
    create index(:threads, [:parent_id])

    create table(:runs) do
      add :thread_id, references(:threads, type: :string, on_delete: :delete_all), null: false
      add :attempt, :integer, null: false
      add :lane, :string
      add :harness, :string
      add :model, :string
      add :os_pid, :integer
      add :session_ref, :text
      add :started_at, :utc_datetime_usec, null: false
      add :ended_at, :utc_datetime_usec
      add :exit_code, :integer
      add :outcome, :string
      add :tokens_in, :bigint
      add :tokens_out, :bigint
      timestamps()
    end

    create unique_index(:runs, [:thread_id, :attempt])
    create index(:runs, [:ended_at])

    # Append-only. A request id makes a resent event a no-op (the runner's buffer, plan 259 §15.12).
    create table(:events) do
      add :thread_id, references(:threads, type: :string, on_delete: :delete_all), null: false
      add :run_id, references(:runs, on_delete: :nilify_all)
      add :seq, :integer, null: false
      add :type, :string, null: false
      add :data, :map, null: false, default: %{}
      add :request_id, :string
      add :at, :utc_datetime_usec, null: false
    end

    create unique_index(:events, [:thread_id, :seq])
    create unique_index(:events, [:thread_id, :request_id], where: "request_id IS NOT NULL")

    create table(:wakes) do
      add :thread_id, references(:threads, type: :string, on_delete: :delete_all), null: false
      add :due_at, :utc_datetime_usec, null: false
      add :prompt, :text
      add :fired_at, :utc_datetime_usec
      timestamps()
    end

    create index(:wakes, [:due_at], where: "fired_at IS NULL")
  end
end
