defmodule Plane.Runner.Proofs do
  @moduledoc """
  The writer's checks, run by the plane and never by the agent (plan 259 §4.2, §7). Every proof must hold for a
  thread to be archived. Kinds:

    * `record_changed_during_run: true` — the record's hash after the run differs from before it
    * `exit_zero: "<command>"` — the command (with `<record>` and `<command>` filled in) exits 0
    * `tool_output_contains: "<text>"` — some tool result of this run contains the text
  """

  def snapshot(nil), do: nil
  def snapshot(%{"record_key" => path}), do: hash(path)
  def snapshot(_), do: nil

  defp hash(path) do
    case File.read(path) do
      {:ok, b} -> :crypto.hash(:sha256, b) |> Base.encode16(case: :lower)
      _ -> :absent
    end
  end

  @doc "Check every proof. Answers `[{name, ok?, detail}]`."
  def check(nil, _before, _tool_texts), do: []

  def check(%{} = writer, before, tool_texts) do
    record = writer["record_key"]

    for p <- List.wrap(writer["proof"]), {k, v} <- p do
      case {k, v} do
        {"record_changed_during_run", true} ->
          after_ = hash(record)

          {k, after_ != before and after_ != :absent,
           if(after_ == before, do: "the record's hash did not change", else: "changed")}

        {"exit_zero", cmd} when is_binary(cmd) ->
          line =
            cmd
            |> String.replace("<record>", record)
            |> String.replace("<command>", writer["command"] || "")

          {out, code} =
            System.cmd("/bin/sh", ["-c", Plane.Home.expand(line)], stderr_to_stdout: true)

          {k, code == 0, "exit #{code}: " <> String.slice(String.trim(out), 0, 300)}

        {"tool_output_contains", text} when is_binary(text) ->
          {k, Enum.any?(tool_texts, &String.contains?(&1, text)),
           "looked for #{inspect(text)} in the run's tool output"}

        {other, _} ->
          {other, false, "unknown proof kind; the loader should have refused it"}
      end
    end
  end
end
