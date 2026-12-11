defmodule Plane.Seats do
  @moduledoc """
  Seats (machines) come from the fleet registry the house derives from the machines themselves
  (`<home>/hodd/data/fleet.json`, `bin/fleet/registry-check.sh derive`), never from a second list (plan 259 §15.2 row 6).
  """

  @spec all() :: %{String.t() => map()}
  def all do
    with {:ok, body} <- File.read(Plane.Home.fleet_file()),
         {:ok, %{"hosts" => hosts}} when is_map(hosts) <- Jason.decode(body) do
      for {name, h} <- hosts, is_map(h), into: %{} do
        {name, %{name: name, roles: h["roles"] || [], state: h["state"] || "unknown"}}
      end
    else
      _ -> %{}
    end
  end

  @spec known?(String.t()) :: boolean()
  def known?(name), do: Map.has_key?(all(), name)

  @doc "This machine's own seat name: `PLANE_SEAT`, else the host name."
  def self_name do
    System.get_env("PLANE_SEAT") ||
      case :inet.gethostname() do
        {:ok, h} -> to_string(h)
        _ -> "localhost"
      end
  end
end
