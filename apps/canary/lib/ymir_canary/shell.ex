defmodule YmirCanary.Shell do
  @moduledoc "Run a door of the house. A door that hangs is killed by coreutils `timeout`, where it exists."

  def run(cmd, args, opts \\ []) do
    seconds = Keyword.get(opts, :timeout_s, 120)

    {cmd, args} =
      case System.find_executable("timeout") do
        nil -> {cmd, args}
        t -> {t, ["--kill-after=5", to_string(seconds), cmd | args]}
      end

    case System.cmd(cmd, args, [stderr_to_stdout: true] ++ Keyword.take(opts, [:cd, :env])) do
      {out, 0} -> {:ok, out}
      {out, code} -> {:error, "exit #{code}: #{tail(out)}"}
    end
  rescue
    e in ErlangError -> {:error, "could not run #{cmd}: #{inspect(e.original)}"}
  end

  @doc "The last words of an output, on one line."
  def tail(text) do
    line = text |> String.split("\n", trim: true) |> Enum.take(-3) |> Enum.join(" | ")
    String.slice(line, max(String.length(line) - 300, 0), 300)
  end
end
