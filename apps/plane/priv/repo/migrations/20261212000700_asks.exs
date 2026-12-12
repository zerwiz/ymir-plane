defmodule Plane.Repo.Migrations.Asks do
  use Ecto.Migration

  # What an agent asks him (plan 259 §15.11 rows 9, 10; §15.2 row 9): a question with buttons, a plan to approve,
  # a secret by name. The value of a secret is never stored here.
  def change do
    create table(:asks, primary_key: false) do
      add :id, :string, primary_key: true
      add :thread_id, references(:threads, type: :string, on_delete: :delete_all), null: false
      add :run_id, :bigint
      add :kind, :string, null: false
      add :text, :text
      add :options, {:array, :map}, null: false, default: []
      add :name, :string
      add :file, :string
      add :why, :text
      add :state, :string, null: false, default: "waiting"
      add :answer, :text
      add :answered_by, :string
      add :asked_at, :utc_datetime_usec, null: false
      add :answered_at, :utc_datetime_usec
    end

    create index(:asks, [:thread_id, :state])
    create index(:asks, [:kind, :state])

    # A thread may read a secret by name once he has set it (the room's own list, or a request he fulfilled).
    alter table(:threads) do
      add :secrets, {:array, :map}, null: false, default: []
    end
  end
end
