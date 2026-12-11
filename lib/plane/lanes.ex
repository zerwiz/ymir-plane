defmodule Plane.Lanes do
  @moduledoc """
  A **lane** is one way to get a mind: a harness and a model (plan 259 §6, §15.7). Lanes are data, so a new
  provider never needs a change here: add it to pi and to the catalogue, then name its model in a room or a thread.

  Lanes come from `<home>/bilskirnir/lanes.yaml` when it exists, else these defaults:

      lanes:
        pi:          { harness: pi }            # the default: every provider pi reaches
        claude-code: { harness: claude-code }   # a job lane with its own subscription and tools

  A lane may fix a `model`, and may be `local: true` (used only when every online lane is down, §6.2).
  The model of a run is, in order: the thread's, the room's, the lane's. It must be listed by `bin/model/catalog.sh`.
  """

  @defaults %{
    "pi" => %{"harness" => "pi"},
    "claude-code" => %{"harness" => "claude-code"}
  }

  @harnesses %{"pi" => Plane.Harness.Pi, "claude-code" => Plane.Harness.ClaudeCode}

  def all do
    file = Path.join(Plane.Home.root(), "bilskirnir/lanes.yaml")

    case File.exists?(file) && YamlElixir.read_from_file(file) do
      {:ok, %{"lanes" => %{} = lanes}} -> lanes
      _ -> @defaults
    end
  end

  def harness_module(name),
    do: Map.get(Application.get_env(:ymir_plane, :harnesses, @harnesses), name)

  @doc """
  The lane a run takes, with its model checked: `{:ok, %{lane, harness, module, model}}` or `{:error, reason, why}`.
  `reason` is a thread reason (`lane_down` when nothing can take it).
  """
  def choose(lane_names, model_wanted) do
    lanes = all()
    names = if lane_names in [nil, []], do: ["pi"], else: lane_names

    Enum.reduce_while(
      names,
      {:error, :lane_down, "no lane named in #{inspect(names)} can run here"},
      fn name, acc ->
        with %{} = lane <- lanes[name] || {:skip, "lane #{name} is not defined"},
             false <- (lane["local"] == true and :local) || false,
             mod when not is_nil(mod) <-
               harness_module(lane["harness"]) ||
                 {:skip, "harness #{lane["harness"]} has no adapter yet"},
             model = model_wanted || lane["model"],
             :ok <- check_model(model) do
          {:halt,
           {:ok,
            %{
              lane: name,
              harness: lane["harness"],
              module: mod,
              model: model,
              local: lane["local"] == true
            }}}
        else
          :local ->
            {:cont,
             merge(
               acc,
               "lane #{name} is local: it is used only when every online lane is measured down"
             )}

          {:skip, why} ->
            {:cont, merge(acc, why)}

          {:refused, why} ->
            {:halt, {:error, :model_refused, why}}
        end
      end
    )
  end

  defp merge({:error, r, w}, why), do: {:error, r, w <> "; " <> why}

  defp check_model(nil),
    do:
      {:refused, "the run names no model; a room or a thread must choose one from the catalogue"}

  defp check_model(model) do
    case Plane.Ymir.model_listed?(model) do
      true ->
        :ok

      false ->
        {:refused, "model #{model} is not in the catalogue (bin/model/catalog.sh); it is refused"}

      {:error, why} ->
        {:refused, "the catalogue cannot be read (#{why}); no model is guessed"}
    end
  end
end
