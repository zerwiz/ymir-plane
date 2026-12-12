defmodule Plane.Proofs do
  @moduledoc """
  The writer's checks, run by the plane and never by the agent (plan 259 §4.2, §7). Every proof must hold for a
  thread to be archived. Kinds:

    * `record_changed_during_run: true` — the record's hash after the run differs from before it
    * `exit_zero: "<command>"` — the command (with `<record>` and `<command>` filled in) exits 0
    * `tool_output_contains: "<text>"` — some tool result (or, in a `command` room, the output) contains the text
    * `shadow_walls: true` — the run was walled, with every shadow folder of its room mounted over its live one
      (`Plane.Shadow`); a run that was not walled never proves anything for a shadow room
  """

  @kinds ~w(record_changed_during_run exit_zero tool_output_contains shadow_walls)

  def kinds, do: @kinds

  def snapshot(nil), do: nil
  def snapshot(%{"record_key" => path}), do: hash(path)
  def snapshot(_), do: nil

  defp hash(path) do
    case File.read(path) do
      {:ok, b} -> :crypto.hash(:sha256, b) |> Base.encode16(case: :lower)
      _ -> :absent
    end
  end

  @doc """
  Check every proof. Answers `[{name, ok?, detail}]`. `ctx` may carry `:shadow` — `%{mounts: n, bound: n}`, the
  shadow folders the room has and the ones the run's walls mounted.
  """
  def check(writer, before, tool_texts, ctx \\ %{})

  def check(nil, _before, _tool_texts, _ctx), do: []

  def check(%{} = writer, before, tool_texts, ctx) do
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

        {"shadow_walls", true} ->
          case ctx[:shadow] do
            %{mounts: n, bound: n} when n > 0 ->
              {k, true, "walled; #{n} shadow folder(s) mounted over the live ones"}

            %{mounts: n, bound: b} ->
              {k, false,
               "#{b} of #{n} shadow folder(s) were mounted; the run was not walled as its room says"}

            _ ->
              {k, false, "the run was not a walled shadow run"}
          end

        {other, _} ->
          {other, false, "unknown proof kind; the loader should have refused it"}
      end
    end
  end
end
