defmodule Plane.Decisions do
  @moduledoc """
  Needs you is the house's decisions ledger (plan 388: a decision is asked once). When a thread opens, the plane asks
  the ledger once through Ymir's door, `bin/agents/decision.sh ask`, with its recommendation and the reason; the
  question is a `judgement` (an agent never chooses it). When he retries or dismisses the thread, the plane records
  his answer with `decision.sh answer`, citing where he said it. The ledger is the one queue; the plane keeps only
  the decision's id on the thread.

  `PLANE_DECISIONS=on` turns it on (off by default, so a dev seat's proof rooms never write the live ledger);
  `PLANE_DECISION_DOOR` names another door (tests).
  """
  require Logger
  import Ecto.Query, only: [from: 2]
  alias Plane.Threads.Thread

  def enabled?,
    do:
      (Application.get_env(:plane, :decisions) || System.get_env("PLANE_DECISIONS")) in [
        "on",
        :on,
        true
      ]

  def door,
    do:
      Application.get_env(:plane, :decision_door) || System.get_env("PLANE_DECISION_DOOR") ||
        Path.join(Plane.Ymir.runtime(), "bin/agents/decision.sh")

  # A slot skipped because the last thread still ran needs nobody unless it keeps happening.
  @quiet ~w(skipped_overlap)

  @doc "Ask the ledger once about an open thread. Answers the decision id, or nil."
  def ask(%Thread{state: "open", reason: reason} = t) when reason not in @quiet do
    if enabled?() and is_nil(t.decision_id) do
      {what, todo} = two_lines(t.verdict)

      q =
        "#{t.title || t.id} (thread #{t.id}) did not prove its work (#{reason}): #{what} Retry it, or dismiss it?"

      case run([
             "ask",
             q,
             "--recommend",
             "Retry #{t.id}",
             "--why",
             todo,
             "--kind",
             "judgement",
             "--by",
             "plane"
           ]) do
        {out, code} when code in [0, 3, 4] ->
          case Regex.run(~r/\b(D-\d+)\b/, out) do
            [_, id] ->
              Plane.Repo.update_all(from(x in Thread, where: x.id == ^t.id),
                set: [decision_id: id]
              )

              Plane.Threads.event(t.id, nil, "decision.asked", %{
                "decision" => id,
                "summary" => "asked once in the decisions ledger as #{id}"
              })

              id

            _ ->
              nil
          end

        {out, code} ->
          Logger.warning(
            "plane: the decisions ledger refused (exit #{code}): #{String.slice(out, 0, 200)}"
          )

          nil
      end
    end
  end

  def ask(_), do: nil

  @doc "Record his answer on the thread's decision (retry or dismiss)."
  def answer(%Thread{decision_id: id} = t, word, who) when is_binary(id) do
    if enabled?() do
      case run(["answer", id, word, "--word", "#{who} in the plane, thread #{t.id}"]) do
        {_, 0} ->
          Plane.Threads.event(t.id, nil, "decision.answered", %{
            "decision" => id,
            "answer" => word,
            "summary" => "#{id} answered: #{word}"
          })

          :ok

        {out, code} ->
          Logger.warning(
            "plane: the decisions ledger did not take the answer (exit #{code}): #{String.slice(out, 0, 200)}"
          )

          :error
      end
    end
  end

  def answer(_, _, _), do: nil

  defp two_lines(nil), do: {"", "Read its steps, then retry or dismiss."}

  defp two_lines(v) do
    case String.split(v, "\n", parts: 2) do
      [a, b] -> {a, b}
      [a] -> {a, "Read its steps, then retry or dismiss."}
    end
  end

  defp run(args) do
    System.cmd("bash", [door() | args], stderr_to_stdout: true)
  rescue
    e -> {Exception.message(e), 127}
  end
end
