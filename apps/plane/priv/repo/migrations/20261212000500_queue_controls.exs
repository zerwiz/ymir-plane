defmodule Plane.Repo.Migrations.QueueControls do
  use Ecto.Migration

  # The handles on the queue (plan 259 §15.4 C13, §15.11 row 7): stop, interrupt, pause, resume, send now.
  def change do
    alter table(:runs) do
      add :stop_request, :string
    end

    alter table(:threads) do
      add :held, :boolean, null: false, default: false
    end

    alter table(:messages) do
      add :priority, :integer, null: false, default: 0
    end
  end
end
