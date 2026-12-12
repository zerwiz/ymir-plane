defmodule Plane.Toon do
  @moduledoc "Reads the house's TOON tables (`name[n]{a,b,c}:` then one quoted row per line) into maps."

  @spec rows(String.t(), String.t()) :: [map()]
  def rows(text, name) do
    lines = String.split(text, "\n")

    case Enum.drop_while(lines, &(not String.starts_with?(String.trim_leading(&1), name <> "["))) do
      [head | rest] ->
        case Regex.run(~r/\{([^}]*)\}/, head) do
          [_, fields] ->
            keys = String.split(fields, ",")

            rest
            |> Enum.take_while(&String.starts_with?(&1, "  "))
            |> Enum.map(fn row ->
              vals = Regex.scan(~r/"((?:[^"\\]|\\.)*)"/, row) |> Enum.map(&List.last/1)
              if length(vals) == length(keys), do: Map.new(Enum.zip(keys, vals)), else: nil
            end)
            |> Enum.reject(&is_nil/1)

          _ ->
            []
        end

      [] ->
        []
    end
  end
end
