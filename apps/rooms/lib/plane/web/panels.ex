defmodule Plane.Web.Panels do
  @moduledoc """
  The thread window's right sidebar (plan 259 §15.10). What the plane can read on its own seat it answers; what needs
  another seat's runner, Skrymir, herdr or the review road says so with a 503 and a sentence, never a fake panel.
  Paths are relative to the thread's worktree: `..`, an absolute path or a NUL is refused with 400.
  """
  import Plug.Conn
  alias Plane.Web.V1

  def answer(conn, id, panel) do
    t = Plane.Threads.get(id)
    path = conn.query_params["path"] || ""

    # A path that leaves the worktree is a bad REQUEST, whatever the thread (2026-12-12): it is refused with 400
    # before the thread is looked up. Asked of a thread that did not exist, it answered 404 and Gimlé's contract
    # check (`desk/tests/rooms_contract.py --check`, "GET /file refuses ..") read the refusal as missing.
    cond do
      panel in ["files", "file"] and not Plane.Window.safe?(path) ->
        V1.err(conn, 400, "bad_path", "A path must stay inside the thread's worktree.")

      is_nil(t) ->
        V1.err(conn, 404, "not_found", "There is no thread #{id}.")

      panel == "changes" ->
        changes(conn, t)

      panel == "pr" ->
        pr(conn, t)

      panel in ["files", "file"] ->
        files(conn, t, panel, path)

      panel == "terminal" ->
        terminal(conn, t)

      panel in ["screen", "preview"] ->
        V1.ok(conn, %{available: false, url: nil, why: "this thread has no #{panel}"})
    end
  end

  # The thread's pull request, read live from the forge (plan 410: landed, not just finished).
  defp pr(conn, %{pr_number: nil} = t), do: V1.ok(conn, %{state: "none", owed: t.owed})

  defp pr(conn, t) do
    gh = System.get_env("PLANE_GH_BIN") || "gh"

    fields =
      "number,url,title,state,isDraft,headRefName,baseRefName,statusCheckRollup,mergedAt,mergedBy"

    args =
      ["pr", "view", Integer.to_string(t.pr_number), "--json", fields] ++
        if(t.pr_repo, do: ["-R", t.pr_repo], else: [])

    case System.cmd(gh, args, stderr_to_stdout: true) do
      {out, 0} ->
        p = Jason.decode!(out)

        state =
          cond do
            p["mergedAt"] -> "merged"
            p["isDraft"] -> "draft"
            true -> String.downcase(p["state"] || "open")
          end

        checks =
          for c <- p["statusCheckRollup"] || [] do
            %{
              name: c["name"] || c["context"],
              state: check_state(c),
              url: c["detailsUrl"] || c["targetUrl"]
            }
          end

        V1.ok(conn, %{
          number: p["number"],
          url: p["url"],
          title: p["title"],
          state: state,
          head: p["headRefName"],
          base: p["baseRefName"],
          checks: checks,
          verdict: nil,
          sealed: state == "merged",
          seal: %{road: nil, by: get_in(p, ["mergedBy", "login"]), at: p["mergedAt"]},
          owed: t.owed
        })

      {out, _} ->
        V1.err(
          conn,
          503,
          "forge_unread",
          "The pull request could not be read: " <> String.slice(String.trim(out), 0, 200)
        )
    end
  rescue
    e ->
      V1.err(
        conn,
        503,
        "forge_unread",
        "The pull request could not be read: " <> Exception.message(e)
      )
  end

  defp check_state(c) do
    case String.upcase(to_string(c["conclusion"] || c["state"] || "")) do
      s when s in ["SUCCESS", "NEUTRAL", "SKIPPED"] -> "passing"
      s when s in ["FAILURE", "ERROR", "CANCELLED", "TIMED_OUT", "ACTION_REQUIRED"] -> "failing"
      _ -> "pending"
    end
  end

  defp files(conn, t, panel, path) do
    case Plane.Window.root(t) do
      {:elsewhere, seat} ->
        V1.err(
          conn,
          503,
          "elsewhere",
          "This thread's files are on #{seat}; the plane reads files on its own seat only, for now."
        )

      {:none, why} ->
        V1.err(conn, 404, "no_files", "Nothing to show: #{why}.")

      {:ok, root} when panel == "files" ->
        case Plane.Window.list(root, path) do
          {:ok, entries} ->
            V1.ok(conn, %{seat: t.seat, root: Path.basename(root), path: path, entries: entries})

          {:error, :not_a_folder} ->
            V1.err(conn, 400, "not_a_folder", "#{path} is a file; read it with /file.")

          {:error, _} ->
            V1.err(conn, 404, "not_found", "There is no folder #{path} here.")
        end

      {:ok, root} ->
        case Plane.Window.read(root, path) do
          {:ok, f} -> V1.ok(conn, f)
          {:error, :not_a_file} -> V1.err(conn, 400, "not_a_file", "#{path} is not a file.")
          {:error, _} -> V1.err(conn, 404, "not_found", "There is no file #{path} here.")
        end
    end
  end

  # A plane run is not a herdr pane: it has no live terminal to join, but its last output is shown.
  defp terminal(conn, t) do
    tail =
      Plane.Threads.events(t.id)
      |> Enum.filter(&(&1.type in ["tool.result", "command.output"]))
      |> Enum.take(-8)
      |> Enum.map_join("\n", &(&1.data["text"] || &1.data["summary"] || ""))
      |> String.split("\n")
      |> Enum.take(-40)
      |> Enum.join("\n")

    V1.ok(conn, %{
      available: false,
      seat: t.seat,
      pane: nil,
      attach: nil,
      tail: tail,
      why: "this thread runs in the plane's runner, not in a herdr pane; its last output is shown"
    })
  end

  defp changes(conn, t) do
    wt = worktree_of(t)

    if wt && File.dir?(wt) do
      base = base_of(wt)

      {numstat, _} =
        System.cmd("git", ["-C", wt, "diff", "--numstat", base], stderr_to_stdout: true)

      files =
        for line <- String.split(numstat, "\n", trim: true),
            [a, r, p] <- [String.split(line, "\t", parts: 3)] do
          {diff, _} = System.cmd("git", ["-C", wt, "diff", base, "--", p], stderr_to_stdout: true)

          %{
            path: p,
            status: "modified",
            added: int(a),
            removed: int(r),
            diff: String.slice(diff, 0, 200_000)
          }
        end

      {head, _} =
        System.cmd("git", ["-C", wt, "branch", "--show-current"], stderr_to_stdout: true)

      V1.ok(conn, %{base: base, head: String.trim(head), files: files})
    else
      V1.err(conn, 503, "no_worktree", "This thread has no worktree on the plane's seat.")
    end
    |> then(&put_resp_header(&1, "x-plane-panel", "changes"))
  end

  defp worktree_of(t) do
    t.worktree ||
      Enum.find_value(Plane.Threads.events(t.id), fn e ->
        e.type == "run.prepared" && get_in(e.data, ["workspace", "worktree"])
      end)
  end

  defp base_of(wt) do
    case System.cmd("git", ["-C", wt, "merge-base", "HEAD", "origin/HEAD"],
           stderr_to_stdout: true
         ) do
      {sha, 0} -> String.trim(sha)
      _ -> "HEAD~0"
    end
  end

  defp int("-"), do: 0
  defp int(s), do: String.to_integer(s)
end
