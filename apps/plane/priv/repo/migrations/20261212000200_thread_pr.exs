defmodule Plane.Repo.Migrations.ThreadPr do
  use Ecto.Migration

  # Landed, not just finished (plan 410, plan 259 §15.5 row 3): a thread that changed code carries its PR.
  def change do
    alter table(:threads) do
      add :pr_repo, :string
      add :pr_number, :integer
      add :pr_url, :text
      add :owed, :string
    end
  end
end
