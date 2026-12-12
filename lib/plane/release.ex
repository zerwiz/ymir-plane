defmodule Plane.Release do
  @moduledoc """
  Release tasks, run by the unit before the plane starts:

      bin/ymir_plane eval "Plane.Release.migrate()"
  """
  @app :ymir_plane

  @doc """
  Run every pending migration. At boot the database may still be starting (a user unit cannot order itself after
  a system service), so this waits for it: `PLANE_DB_WAIT_S` seconds, default 120.
  """
  def migrate do
    Application.load(@app)

    deadline =
      System.monotonic_time(:second) + String.to_integer(System.get_env("PLANE_DB_WAIT_S", "120"))

    for repo <- Application.fetch_env!(@app, :ecto_repos) do
      migrate_repo(repo, deadline)
    end

    :ok
  end

  defp migrate_repo(repo, deadline) do
    Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    |> case do
      {:ok, _, _} -> :ok
      other -> raise "migrate: #{inspect(other)}"
    end
  rescue
    e ->
      if System.monotonic_time(:second) < deadline do
        IO.puts(
          :stderr,
          "plane: the database does not answer yet (#{Exception.message(e)}); waiting"
        )

        Process.sleep(2_000)
        migrate_repo(repo, deadline)
      else
        reraise e, __STACKTRACE__
      end
  end
end
