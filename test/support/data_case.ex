defmodule Plane.DataCase do
  @moduledoc "Tests that touch the database, each in its own sandboxed transaction."
  use ExUnit.CaseTemplate

  using do
    quote do
      alias Plane.Repo
      import Ecto.Query
      import Plane.DataCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Plane.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end
end
