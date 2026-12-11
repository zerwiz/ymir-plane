defmodule Plane.Ymir do
  @moduledoc """
  The house's own doors the plane uses, run from Ymir's pinned runtime (`PLANE_YMIR_RUNTIME`, default
  `ymir-runtime` in the user's home). The plane never keeps its own copy of what these doors know.

    * `bin/model/catalog.sh --has <provider/model>` — the only list of models a run may name
    * `bin/agents/project-target.sh worktree <project> <id>` — a Yggdrasil worktree in the project's own clone
  """
  require Logger

  def runtime,
    do: System.get_env("PLANE_YMIR_RUNTIME") || Path.join(System.user_home!(), "ymir-runtime")

  def catalog_path,
    do:
      Application.get_env(:ymir_plane, :catalog) || System.get_env("PLANE_CATALOG") ||
        Path.join(runtime(), "bin/model/catalog.sh")

  @doc "Is this model in the catalogue? `{:error, why}` when the catalogue cannot be read: a refusal, never a guess."
  @spec model_listed?(String.t()) :: true | false | {:error, String.t()}
  def model_listed?(model) when is_binary(model) and model != "" do
    key = {__MODULE__, :model, model}

    case :persistent_term.get(key, nil) do
      {at, v} when is_integer(at) ->
        if System.monotonic_time(:second) - at < 600, do: v, else: ask_catalog(model, key)

      _ ->
        ask_catalog(model, key)
    end
  end

  def model_listed?(_), do: false

  defp ask_catalog(model, key) do
    path = catalog_path()

    if File.exists?(path) do
      {_, code} = System.cmd("bash", [path, "--has", model], stderr_to_stdout: true)

      v =
        case code do
          0 -> true
          1 -> false
          n -> {:error, "the catalogue answered exit #{n}"}
        end

      if is_boolean(v), do: :persistent_term.put(key, {System.monotonic_time(:second), v})
      v
    else
      {:error, "no catalogue at #{path}"}
    end
  end

  @doc """
  A worktree for a thread, on `eindri/<id>`, made by the house's own road in the project's own clone. Answers
  `{:ok, %{worktree: path, branch: b}}` or `{:none, why}`.
  """
  def worktree(project, id) when is_binary(project) and is_binary(id) do
    door =
      Application.get_env(:ymir_plane, :project_target) ||
        Path.join(runtime(), "bin/agents/project-target.sh")

    if File.exists?(door) do
      {out, code} =
        System.cmd("bash", [door, "worktree", project, id],
          stderr_to_stdout: true,
          env: [{"YMIR_WORKTREE_ROAD", "bilskirnir"}, {"YMIR_WORKTREE_OWNER", "ymir-plane"}]
        )

      rows =
        for line <- String.split(out, "\n", trim: true),
            [k, v] <- [String.split(line, "\t", parts: 2)],
            into: %{},
            do: {k, v}

      cond do
        code != 0 ->
          {:none, String.trim(out) |> String.slice(0, 400)}

        rows["worktree"] in [nil, ""] ->
          {:none, rows["how"] || "the project has no worktree road"}

        true ->
          {:ok, %{worktree: rows["worktree"], branch: rows["branch"], created: rows["created"]}}
      end
    else
      {:none, "no project-target door at #{door}"}
    end
  end

  def worktree(_, _), do: {:none, "the thread names no project"}
end
