defmodule Plane.Repo.Migrations.ChatQueueRunners do
  use Ecto.Migration

  # Plan 259 §15.2 rows 1, 3, 4, 6 and §15.12: chat threads with a turn queue, receipts for every write, child
  # threads, placement on a seat, runs executed by a seat runner.
  def change do
    alter table(:threads) do
      add :not_before, :utc_datetime_usec
      add :model, :string
      add :lanes, {:array, :string}, null: false, default: []
      add :effort, :string
      add :mode, :string
      add :purpose, :text
      add :pinned, :boolean, null: false, default: false
      add :hidden, :boolean, null: false, default: false
      add :session_ref, :text
      add :branch, :string
      add :worktree, :text
    end

    create index(:threads, [:seat, :state])

    alter table(:runs) do
      add :executor, :string
      add :heartbeat_at, :utc_datetime_usec
      add :message_id, :string
    end

    create table(:messages, primary_key: false) do
      add :id, :string, primary_key: true
      add :thread_id, references(:threads, type: :string, on_delete: :delete_all), null: false
      add :text, :text, null: false
      add :pasted, {:array, :text}, null: false, default: []
      add :mode, :string, null: false, default: "queue"
      add :state, :string, null: false, default: "queued"
      add :by, :string
      add :from_thread, :string
      add :request_id, :string
      add :sent_at, :utc_datetime_usec
      timestamps()
    end

    create index(:messages, [:thread_id, :state, :inserted_at])
    create unique_index(:messages, [:thread_id, :request_id], where: "request_id IS NOT NULL")

    # A write sent twice with the same request id gets the same receipt and is done once.
    create table(:receipts, primary_key: false) do
      add :id, :string, primary_key: true
      add :request_id, :string, null: false
      add :action, :string, null: false
      add :target, :string
      add :by, :string
      add :response, :map, null: false, default: %{}
      add :at, :utc_datetime_usec, null: false
    end

    create unique_index(:receipts, [:request_id, :action])
  end
end
