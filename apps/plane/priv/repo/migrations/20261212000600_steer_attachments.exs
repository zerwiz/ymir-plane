defmodule Plane.Repo.Migrations.SteerAttachments do
  use Ecto.Migration

  # Steering a running turn, and attachments with a message (plan 259 §15.14).
  def change do
    alter table(:messages) do
      add :attachments, {:array, :map}, null: false, default: []
    end
  end
end
