defmodule Plane.Repo.Migrations.ThreadDecision do
  use Ecto.Migration

  # Needs you is the decisions ledger (plan 388): an open thread is asked once, and its answer is recorded there.
  def change do
    alter table(:threads) do
      add :decision_id, :string
    end
  end
end
