defmodule Plane.Runner.Secrets do
  @moduledoc """
  The secrets a run may read, by name, from the home's vault, at the moment the run starts (plan 259 §6.3, §15.2
  row 9). The list is the room's own `secrets:` and the requests he fulfilled for this thread. The value is read
  through Ymir's door (`bin/vault/hodd.sh get <file> <NAME>`), handed to the harness in its environment, and masked
  in every event the run reports. It is never stored by the plane, never written to a file, never sent over the road.
  """
  require Logger

  def door,
    do: System.get_env("PLANE_VAULT_DOOR") || Path.join(Plane.Ymir.runtime(), "bin/vault/hodd.sh")

  @doc "Answers `{env, values}`: the variables to set and the values to mask."
  def read(list) do
    list
    |> Enum.uniq_by(& &1["name"])
    |> Enum.reduce({%{}, []}, fn %{"name" => name, "file" => file}, {env, vals} ->
      case System.cmd("bash", [door(), "get", file, name], stderr_to_stdout: false) do
        {v, 0} when v != "" ->
          v = String.trim_trailing(v, "\n")
          {Map.put(env, name, v), [v | vals]}

        _ ->
          Logger.warning(
            "plane runner: the secret #{name} could not be read from #{file}; the run goes on without it"
          )

          {env, vals}
      end
    end)
  rescue
    _ -> {%{}, []}
  end

  @doc "Mask every secret value in an event's data (the generic shapes are masked by the plane as well)."
  def mask(data, []), do: data

  def mask(v, vals) when is_binary(v),
    do:
      Enum.reduce(vals, v, fn s, acc ->
        if byte_size(s) >= 4, do: String.replace(acc, s, "[masked]"), else: acc
      end)

  def mask(v, vals) when is_list(v), do: Enum.map(v, &mask(&1, vals))
  def mask(v, vals) when is_map(v), do: Map.new(v, fn {k, x} -> {k, mask(x, vals)} end)
  def mask(v, _), do: v
end
