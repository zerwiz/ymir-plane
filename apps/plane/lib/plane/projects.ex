defmodule Plane.Projects do
  @moduledoc """
  Projects come from the home's project registry (`<home>/hodd/identity/projects.yaml`), never from a second list
  (plan 259 §15.2 row 13). Read on demand; the file is small.
  """

  @spec all() :: %{String.t() => map()}
  def all do
    with {:ok, doc} <- YamlElixir.read_from_file(Plane.Home.projects_file()),
         list when is_list(list) <- doc["projects"] do
      for %{"id" => id} = p <- list, into: %{} do
        {id, %{id: id, name: p["name"], machine: p["machine"], clones: p["clones"] || %{}}}
      end
    else
      _ -> %{}
    end
  end

  @spec known?(String.t()) :: boolean()
  def known?(id), do: Map.has_key?(all(), id)
end
