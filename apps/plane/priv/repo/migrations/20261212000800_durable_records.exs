defmodule Plane.Repo.Migrations.DurableRecords do
  use Ecto.Migration

  # Plan 392 step 3: the shared jobs (386), the decisions (388) and the PR queue (391), durable across a restart.
  # Each row is keyed by the record's own id in the house's door, so a second read is the same row (rule 2).
  def change do
    create table(:record_jobs, primary_key: false) do
      add :key, :string, primary_key: true
      add :job, :string, null: false
      add :piece, :string
      add :state, :string
      add :holder, :string
      add :owner, :string
      add :raw, :map, null: false, default: %{}
      add :first_seen, :utc_datetime_usec, null: false
      add :last_seen, :utc_datetime_usec, null: false
      add :gone_at, :utc_datetime_usec
    end

    create table(:record_decisions, primary_key: false) do
      add :id, :string, primary_key: true
      add :question, :text
      add :status, :string
      add :kind, :string
      add :recommend, :text
      add :answer, :text
      add :asked_at, :string
      add :raw, :map, null: false, default: %{}
      add :first_seen, :utc_datetime_usec, null: false
      add :last_seen, :utc_datetime_usec, null: false
    end

    create table(:record_prs, primary_key: false) do
      add :key, :string, primary_key: true
      add :repo, :string, null: false
      add :number, :integer, null: false
      add :title, :text
      add :state, :string
      add :waits_on, :string
      add :updated, :string
      add :raw, :map, null: false, default: %{}
      add :first_seen, :utc_datetime_usec, null: false
      add :last_seen, :utc_datetime_usec, null: false
      add :gone_at, :utc_datetime_usec
    end

    create table(:record_reads) do
      add :source, :string, null: false
      add :ok, :boolean, null: false
      add :rows, :integer
      add :detail, :text
      add :at, :utc_datetime_usec, null: false
    end

    create index(:record_reads, [:source, :at])
  end
end
