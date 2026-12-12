defmodule Plane.Permissions do
  @moduledoc """
  What a run may do, read from the home's one permissions file (`<home>/config/permissions.yaml`, plan 394) through
  Ymir's own reader, `bin/records/permissions.sh get tools`. The plane keeps no second store: it asks each time (a
  minute's cache) and enforces what the file says, the first door to do so for `tools`.

  Modes, narrowest first: `read-only` · `ask` · `auto-edit` · `full`. A project's own row wins over `tools.default`.
  A thread may narrow it (its contract mode `ask` or `plan`), never widen it; a plan he approved lets an `ask` thread
  act. With no permissions file the door says "keep your own setting", and the plane keeps `full` inside its walls.
  """

  @modes ~w(read-only ask auto-edit full)

  def modes, do: @modes

  def door,
    do:
      Application.get_env(:plane, :permissions_door) || System.get_env("PLANE_PERMISSIONS_DOOR") ||
        Path.join(Plane.Ymir.runtime(), "bin/records/permissions.sh")

  @doc "The `tools` section, or `:none` when there is no file (the door's exit 3), or `{:invalid, why}`."
  def tools do
    key = {__MODULE__, :tools}

    case :persistent_term.get(key, nil) do
      {at, v} when is_integer(at) ->
        if System.monotonic_time(:second) - at < 60, do: v, else: fetch(key)

      _ ->
        fetch(key)
    end
  end

  def forget, do: :persistent_term.erase({__MODULE__, :tools})

  defp fetch(key) do
    v =
      case System.cmd("bash", [door(), "get", "tools"], stderr_to_stdout: true) do
        {out, 0} ->
          case Jason.decode(out) do
            {:ok, %{} = m} -> m
            _ -> {:invalid, "the permissions door answered something that is not JSON"}
          end

        {_, 3} ->
          :none

        {out, code} ->
          {:invalid,
           "the permissions door refused (exit #{code}): " <>
             String.slice(String.trim(out), 0, 200)}
      end

    :persistent_term.put(key, {System.monotonic_time(:second), v})
    v
  rescue
    e -> {:invalid, Exception.message(e)}
  end

  @doc """
  The effective permission for a run: `%{"mode", "from", "extra_roots", "secret_paths"}`. An invalid file is a
  refusal, never a guess: the run is `read-only` and says why.
  """
  def effective(project, thread_mode) do
    base =
      case tools() do
        :none ->
          %{
            "mode" => "full",
            "from" => "no permissions file: the plane's own setting",
            "extra_roots" => [],
            "secret_paths" => []
          }

        {:invalid, why} ->
          %{
            "mode" => "read-only",
            "from" => "the permissions file cannot be read (#{why}); nothing is widened",
            "extra_roots" => [],
            "secret_paths" => []
          }

        %{} = t ->
          row = get_in(t, ["projects", project || ""]) || %{}
          mode = row["mode"] || t["default"] || "ask"
          from = if row["mode"], do: "tools.projects.#{project}", else: "tools.default"

          %{
            "mode" => valid(mode),
            "from" => from,
            "extra_roots" => List.wrap(row["extra_roots"]),
            "secret_paths" => List.wrap(row["secret_paths"])
          }
      end

    narrow(base, thread_mode)
  end

  defp valid(m) when m in @modes, do: m
  defp valid(_), do: "read-only"

  # A thread may narrow; an approved plan (mode act) lets an `ask` thread act inside the walls.
  defp narrow(%{"mode" => m} = p, tm) when tm in ["ask", "plan"],
    do: %{p | "mode" => min_mode(m, "ask")}

  defp narrow(%{"mode" => "ask"} = p, "act"),
    do: %{p | "mode" => "full", "from" => p["from"] <> ", a plan he approved"}

  defp narrow(p, _), do: p

  defp min_mode(a, b),
    do:
      Enum.at(
        @modes,
        min(Enum.find_index(@modes, &(&1 == a)), Enum.find_index(@modes, &(&1 == b)))
      )
end
