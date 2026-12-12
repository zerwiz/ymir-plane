defmodule Plane.Window do
  @moduledoc """
  What the thread window needs beyond the record (plan 259 §15.10, §15.11, §15.14): the thread's files, a turn's
  attachments, the commands `/` offers, a fork of the conversation, a move to another seat or project, and steering a
  running turn. Files are read on the plane's own seat with Skrymir's rules (paths stay inside the worktree, at most
  512 KiB of text); a thread on another seat says so until its runner carries files.
  """
  import Ecto.Query
  alias Plane.{Repo, Threads}
  alias Plane.Threads.{Message, Run, Thread}

  @max_text 512 * 1024
  @max_attach 5 * 1024 * 1024

  # ── files ──

  @doc "The folder a thread's files are read from on this seat, or `{:elsewhere, seat}` / `{:none, why}`."
  def root(%Thread{} = t) do
    wt =
      t.worktree ||
        Enum.find_value(Threads.events(t.id), fn e ->
          e.type == "run.prepared" && get_in(e.data, ["workspace", "worktree"])
        end)

    attachments = attachments_dir(t.id)

    cond do
      t.seat && t.seat != Plane.Role.seat() -> {:elsewhere, t.seat}
      is_binary(wt) and File.dir?(wt) -> {:ok, wt}
      File.dir?(attachments) -> {:ok, Path.dirname(attachments)}
      true -> {:none, "this thread has no worktree and no attachments on this seat"}
    end
  end

  def safe?(path),
    do:
      not (String.starts_with?(path, "/") or String.contains?(path, "\0") or
             ".." in Path.split(path))

  def list(root, path) do
    dir = Path.join(root, path)

    case File.ls(dir) do
      {:ok, names} ->
        entries =
          for n <- Enum.sort(names), n != ".git" do
            full = Path.join(dir, n)

            case File.lstat(full) do
              {:ok, %{type: :directory}} -> %{name: n, type: "dir"}
              {:ok, %{type: :regular, size: size}} -> %{name: n, type: "file", size: size}
              {:ok, %{type: :symlink}} -> %{name: n, type: "link"}
              _ -> %{name: n, type: "other"}
            end
          end

        {:ok, entries}

      {:error, :enotdir} ->
        {:error, :not_a_folder}

      {:error, _} ->
        {:error, :not_found}
    end
  end

  def read(root, path) do
    full = Path.join(root, path)

    with {:ok, %{type: :regular, size: size}} <- File.lstat(full),
         {:ok, fd} <- File.open(full, [:read, :binary]) do
      bytes = IO.binread(fd, min(size, @max_text))
      File.close(fd)
      bytes = if bytes == :eof, do: "", else: bytes

      if String.valid?(bytes) and not String.contains?(bytes, "\0") do
        {:ok, %{path: path, size: size, text: bytes, truncated: size > @max_text, binary: false}}
      else
        mime = MIME.from_path(path)

        if String.starts_with?(mime, "image/") and size <= @max_text,
          do:
            {:ok,
             %{
               path: path,
               size: size,
               binary: true,
               mime: mime,
               base64: Base.encode64(bytes),
               truncated: false
             }},
          else:
            {:ok,
             %{path: path, size: size, binary: true, mime: mime, truncated: size > @max_text}}
      end
    else
      {:ok, _} -> {:error, :not_a_file}
      _ -> {:error, :not_found}
    end
  end

  # ── attachments ──

  def attachments_dir(thread_id),
    do: Path.join([state_dir(), "threads", thread_id, "files", "attachments"])

  defp state_dir,
    do:
      System.get_env("PLANE_STATE_DIR") ||
        Path.join(
          System.get_env("XDG_STATE_HOME") || Path.join(System.user_home!(), ".local/state"),
          "ymir-plane"
        )

  @doc "Check and keep a message's attachments (at most 5 MB together). Answers what the message records."
  def keep_attachments(_thread_id, []), do: {:ok, []}

  def keep_attachments(thread_id, list) when is_list(list) do
    decoded =
      for a <- list do
        name = a["name"] |> to_string() |> Path.basename()
        {name, a["mime"], Base.decode64(a["base64"] || "")}
      end

    cond do
      Enum.any?(decoded, fn {n, _, d} -> n in ["", ".", ".."] or d == :error end) ->
        {:error, "an attachment needs a name and its content in base64"}

      Enum.sum(Enum.map(decoded, fn {_, _, {:ok, b}} -> byte_size(b) end)) > @max_attach ->
        {:error, "attachments are at most 5 MB together"}

      true ->
        dir = attachments_dir(thread_id)
        File.mkdir_p!(dir)

        {:ok,
         for {n, mime, {:ok, b}} <- decoded do
           File.write!(Path.join(dir, n), b)

           %{
             "name" => n,
             "mime" => mime || MIME.from_path(n),
             "size" => byte_size(b),
             "base64" => Base.encode64(b)
           }
         end}
    end
  end

  # ── the commands `/` offers (plan 259 §15.14) ──

  def commands(%Thread{}, actions) do
    verbs =
      for a <- actions, a in ~w(retry dismiss stop interrupt pause resume fork archive) do
        %{name: a, kind: "verb", about: verb_about(a)}
      end

    verbs ++ skills()
  end

  defp verb_about("retry"), do: "Retry this thread as a new run"
  defp verb_about("dismiss"), do: "Dismiss this failure; it is archived, not a success"
  defp verb_about("stop"), do: "Stop the running turn; the history is kept"
  defp verb_about("interrupt"), do: "End this turn and wait for the next message"
  defp verb_about("pause"), do: "Hold the thread after its current turn"
  defp verb_about("resume"), do: "Let the thread go on"
  defp verb_about("fork"), do: "Start a new thread from this conversation"
  defp verb_about("archive"), do: "Archive this thread"

  @doc "The house's skills, from Ymir's shelf (name and one line), never a second list."
  def skills do
    shelf = Path.join(Plane.Ymir.runtime(), ".agents/skills")

    case File.ls(shelf) do
      {:ok, names} ->
        for n <- Enum.sort(names), md = Path.join([shelf, n, "SKILL.md"]), File.regular?(md) do
          head = md |> File.read!() |> String.slice(0, 2000)

          about =
            Regex.run(~r/^description:\s*"?(.+?)"?\s*$/m, head) |> then(&(&1 && List.last(&1))) ||
              ""

          %{name: n, kind: "skill", about: String.slice(about, 0, 200)}
        end

      _ ->
        []
    end
  end

  # ── fork and move ──

  @doc "A new thread holding this conversation up to `at_seq`, as context, on the same seat and project."
  def fork(%Thread{} = t, at_seq, who) do
    said =
      for e <- Threads.events(t.id),
          e.seq <= at_seq,
          e.type in ["user.message", "agent.message"],
          e.data["kind"] in [nil],
          text = e.data["text"] || e.data["summary"],
          text not in [nil, ""] do
        who_said = if e.type == "user.message", do: "He", else: "The agent"
        "#{who_said}: #{text}"
      end

    text =
      "This thread is a fork of thread @#{t.id} (#{t.title}). The conversation so far, as context:\n\n" <>
        Enum.join(said, "\n\n") <> "\n\nGo on from here."

    Threads.create_chat(%{
      text: text,
      title: "Fork of " <> (t.title || t.id),
      project: t.project_id,
      seat: t.seat,
      model: t.model,
      lanes: t.lanes,
      by: who
    })
  end

  @doc "Move a thread that is not running to another seat or project."
  def move(%Thread{state: "running"}, _, _), do: {:error, :not_now}

  def move(%Thread{} = t, "seat", seat) when is_binary(seat) do
    if Plane.Seats.known?(seat) or Plane.Seats.all() == %{},
      do: {:ok, t |> Ecto.Changeset.change(seat: seat) |> Repo.update!()},
      else: {:error, {:unknown, "seat #{seat} is not in the fleet registry"}}
  end

  def move(%Thread{} = t, "project", project) when is_binary(project) do
    if Plane.Projects.known?(project) or Plane.Projects.all() == %{},
      do:
        {:ok,
         t
         |> Ecto.Changeset.change(project_id: project, worktree: nil, branch: nil)
         |> Repo.update!()},
      else: {:error, {:unknown, "project #{project} is not in the project registry"}}
  end

  def move(_, to, _),
    do: {:error, {:unknown, "a thread moves to a seat or a project, not #{inspect(to)}"}}

  # ── steering a running turn (plan 259 §15.14) ──

  @doc """
  Steer a running turn: the message reaches the agent now (after its current tool calls), not after the turn. A thread
  that is not running takes it as a queued message instead.
  """
  def steer(%Thread{state: "running"} = t, text, who) do
    m =
      Repo.insert!(%Message{
        id: Message.new_id(),
        thread_id: t.id,
        text: text,
        mode: "steer",
        state: "sending",
        by: who
      })

    Threads.event(t.id, nil, "user.message", %{
      "message" => m.id,
      "by" => who,
      "mode" => "steer",
      "summary" => String.slice(text, 0, 160)
    })

    {:ok, m}
  end

  def steer(%Thread{} = t, text, who), do: Threads.queue_message(t.id, text, by: who)

  @doc "Steering messages waiting for the runs this runner holds."
  def steers_for(run_ids) do
    Repo.all(
      from m in Message,
        join: r in Run,
        on: r.thread_id == m.thread_id and is_nil(r.ended_at),
        where: r.id in ^run_ids and m.mode == "steer" and m.state == "sending",
        select: %{"run_id" => r.id, "kind" => "steer", "message_id" => m.id, "text" => m.text}
    )
  end

  def steered(message_id) do
    Repo.update_all(from(m in Message, where: m.id == ^message_id),
      set: [state: "sent", sent_at: DateTime.utc_now()]
    )
  end
end
