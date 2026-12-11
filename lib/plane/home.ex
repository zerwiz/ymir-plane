defmodule Plane.Home do
  @moduledoc """
  Where the operator's home is, and the files the plane reads from it. The plane never writes the home.

  Order: the `:home` application setting (tests), `PLANE_HOME_DIR`, `YMIR_HOME`, then `Documents/ymirhome` under the user's home
  (Ymir's default, resolved the same way `bin/vault/hoard-lib.sh` resolves it).
  """

  def root do
    Application.get_env(:ymir_plane, :home) ||
      System.get_env("PLANE_HOME_DIR") ||
      System.get_env("YMIR_HOME") ||
      Path.join(System.user_home!(), "Documents/ymirhome")
  end

  def rooms_dir, do: System.get_env("PLANE_ROOMS_DIR") || Path.join(root(), "bilskirnir/rooms")

  def writers_dir,
    do: System.get_env("PLANE_WRITERS_DIR") || Path.join(root(), "bilskirnir/writers")

  def projects_file, do: Path.join(root(), "hodd/identity/projects.yaml")
  def fleet_file, do: Path.join(root(), "hodd/data/fleet.json")

  @doc "Expand a leading `~/` against the plane user's home."
  def expand("~/" <> rest), do: Path.join(System.user_home!(), rest)
  def expand(path), do: path
end
