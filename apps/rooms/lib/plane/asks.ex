defmodule Plane.Asks do
  @moduledoc """
  What an agent asks him, and how his answer goes back (plan 259 §15.11 rows 9 and 10, §15.2 row 9, the contract's
  Question, PlanForApproval and SecretRequest).

  The agent asks through `bilskirnir-run ask | plan | secret` and ends its turn. The plane records the ask, the thread
  waits (a question or a plan) or opens as `needs_secret`, and his answer comes back as the thread's next message:

    * a question's answer — the option he chose, by its label;
    * a plan — approved (the next turn may act) or rejected (it stays in plan mode), with his note;
    * a secret — only that the name is now set in the vault. **The value never passes through the plane**; the next
      run reads it from the vault by name (`bin/vault/hodd.sh get <file> <NAME>`) and it is masked in every event.
  """
  import Ecto.Query
  alias Plane.{Repo, Threads}
  alias Plane.Threads.{Ask, Thread}

  @name ~r/^[A-Z][A-Z0-9_]{1,63}$/
  @secret_file ~r/^secrets\/[a-z0-9._-]+\.env$/

  def for_thread(thread_id, kinds \\ ~w(question plan secret)) do
    Repo.all(
      from a in Ask, where: a.thread_id == ^thread_id and a.kind in ^kinds, order_by: a.asked_at
    )
  end

  def get(id), do: Repo.get(Ask, id)

  @doc "Record what the run asked. `asked` is `%{\"kind\" => ...}` as the runner reports it."
  def record(%Thread{} = t, run_id, %{"kind" => "question"} = a) do
    opts =
      a["options"]
      |> List.wrap()
      |> Enum.take(6)
      |> Enum.with_index()
      |> Enum.map(fn {label, i} -> %{"id" => <<?a + i>>, "label" => to_string(label)} end)

    if length(opts) < 2,
      do: {:error, "a question needs two to six options"},
      else: insert(t, run_id, "question", text: a["text"], options: opts)
  end

  def record(%Thread{} = t, run_id, %{"kind" => "plan"} = a),
    do: insert(t, run_id, "plan", text: a["text"])

  def record(%Thread{} = t, run_id, %{"kind" => "secret"} = a) do
    cond do
      not Regex.match?(@name, a["name"] || "") ->
        {:error, "a secret's name is CAPITALS, digits and _ (e.g. EXAMPLE_API_KEY)"}

      not Regex.match?(@secret_file, a["file"] || "") ->
        {:error,
         "a secret's file is a .env file on the vault's secret shelf, named as the contract's file pattern says"}

      true ->
        insert(t, run_id, "secret", name: a["name"], file: a["file"], why: a["why"])
    end
  end

  def record(_, _, _), do: {:error, "unknown ask"}

  defp insert(t, run_id, kind, fields) do
    a =
      Repo.insert!(
        struct(
          Ask,
          [
            id: Ask.new_id(kind),
            thread_id: t.id,
            run_id: run_id,
            kind: kind,
            asked_at: DateTime.utc_now()
          ] ++ fields
        )
      )

    Threads.event(t.id, run_id, "ask." <> kind, %{"ask" => a.id, "summary" => summary(a)})
    {:ok, a}
  end

  defp summary(%Ask{kind: "question"} = a), do: "asks: " <> String.slice(a.text || "", 0, 140)
  defp summary(%Ask{kind: "plan"}), do: "a plan waits for approval"
  defp summary(%Ask{kind: "secret"} = a), do: "asks for the secret #{a.name} (#{a.file})"

  # ── his answers ──

  def answer_question(thread_id, id, option, who) do
    with %Ask{kind: "question", state: "waiting", thread_id: ^thread_id} = a <-
           get(id) || {:error, :not_found},
         %{"label" => label} <-
           Enum.find(a.options, &(&1["id"] == option)) || {:error, :bad_option} do
      close(a, label, who)

      Threads.queue_message(thread_id, "[his answer to #{a.id}: #{a.text}] #{label}",
        by: who,
        force: true
      )
    else
      %Ask{} -> {:error, :not_now}
      e -> e
    end
  end

  def decide_plan(thread_id, id, verdict, note, who) when verdict in ["approved", "rejected"] do
    case get(id) do
      %Ask{kind: "plan", state: "waiting", thread_id: ^thread_id} = a ->
        close(a, verdict, who, verdict)

        line =
          if verdict == "approved",
            do: "[plan #{a.id} approved] Go ahead with the plan.#{note_line(note)}",
            else: "[plan #{a.id} rejected] Do not act on it.#{note_line(note)} Write a new plan."

        if verdict == "approved",
          do: Repo.update_all(from(t in Thread, where: t.id == ^thread_id), set: [mode: "act"])

        Threads.queue_message(thread_id, line, by: who, force: true)

      %Ask{} ->
        {:error, :not_now}

      nil ->
        {:error, :not_found}
    end
  end

  def secret_fulfilled(id, name, who) do
    case get(id) do
      %Ask{kind: "secret", state: "waiting", name: ^name} = a ->
        close(a, "set", who, "fulfilled")
        t = Threads.get(a.thread_id)
        grants = Enum.uniq((t.secrets || []) ++ [%{"name" => a.name, "file" => a.file}])
        Repo.update_all(from(x in Thread, where: x.id == ^t.id), set: [secrets: grants])

        Threads.queue_message(
          t.id,
          "[secret #{a.name} is now set in #{a.file}] It is in your environment as $#{a.name}. Go on.",
          by: who,
          force: true
        )

      %Ask{kind: "secret", state: "waiting"} ->
        {:error, :wrong_name}

      %Ask{} ->
        {:error, :not_now}

      nil ->
        {:error, :not_found}
    end
  end

  defp close(a, answer, who, state \\ "answered") do
    a
    |> Ecto.Changeset.change(
      state: state,
      answer: answer,
      answered_by: who,
      answered_at: DateTime.utc_now()
    )
    |> Repo.update!()

    Threads.event(a.thread_id, nil, "ask.answered", %{
      "ask" => a.id,
      "state" => state,
      "summary" => "#{a.id} #{state} by #{who}"
    })
  end

  defp note_line(n) when n in [nil, ""], do: ""
  defp note_line(n), do: " His note: " <> n

  # ── on the wire (the contract's shapes) ──

  def question(%Ask{} = a),
    do: %{
      id: a.id,
      text: a.text,
      state: a.state,
      options: Enum.map(a.options, &%{id: &1["id"], label: &1["label"]}),
      answer: a.answer
    }

  def plan(%Ask{} = a), do: %{id: a.id, text: a.text, state: a.state, asked_at: a.asked_at}

  def secret(%Ask{} = a),
    do: %{
      id: a.id,
      thread_id: a.thread_id,
      name: a.name,
      file: a.file,
      why: a.why,
      state: a.state,
      asked_at: a.asked_at
    }

  def waiting_secrets,
    do:
      Repo.all(
        from a in Ask, where: a.kind == "secret" and a.state == "waiting", order_by: a.asked_at
      )
end
