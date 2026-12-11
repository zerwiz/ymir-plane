defmodule Plane.Repo.Migrations.ThreadLaneLimit do
  use Ecto.Migration

  # Retry at the limit, then lane fallback (plan 259 §15.4 C28, §15.5 row 10): which lane the next run takes, and how
  # long this thread has already waited for limits. A wait is the thread's own `not_before`, so it survives a restart.
  def change do
    alter table(:threads) do
      add :lane, :string
      add :limit_wait_s, :integer, null: false, default: 0
    end
  end
end
