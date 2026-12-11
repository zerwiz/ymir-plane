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

    cond do
      is_nil(t) ->
        V1.err(conn, 404, "not_found", "There is no thread #{id}.")

      panel in ["files", "file"] and unsafe?(path) ->
        V1.err(conn, 400, "bad_path", "A path must stay inside the thread's worktree.")

      panel == "changes" ->
        changes(conn, t)

      panel == "pr" ->
        pr(conn, t)

      panel in ["screen", "preview"] ->
        V1.ok(conn, %{available: false, url: nil, why: "this thread has no #{panel}"})

      true ->
        V1.err(
          conn,
          503,
          "not_built",
          "The #{panel} panel is not built in the plane yet (plan 259 §15.10)."
        )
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

  defp unsafe?(path),
    do: String.starts_with?(path, "/") or String.contains?(path, "\0") or ".." in Path.split(path)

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
