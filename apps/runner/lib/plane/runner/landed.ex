defmodule Plane.Runner.Landed do
  @moduledoc """
  Landed, not just finished (plan 410; plan 387 rule 8: a claim of done is checked on the artifact). A run that
  worked in a worktree is done only when its work has left the disk:

    * nothing changed (no commit ahead of the base, a clean tree)  → holds: nothing to land
    * uncommitted changes                                          → owed: commit
    * commits that the remote does not have                        → owed: push
    * pushed, and no pull request for the branch                   → owed: pr
    * a pull request for the branch                                → holds, and the PR is recorded on the thread

  Read with `git` and `gh` on this seat (`PLANE_GH_BIN` for a stand-in), never from the agent's word.
  """

  @spec check(Path.t()) :: {:ok, map()} | {:owed, String.t(), String.t()}
  def check(wt) do
    with {:ok, head} <- git(wt, ["rev-parse", "HEAD"]),
         {:ok, branch} <- git(wt, ["branch", "--show-current"]),
         {:ok, dirty} <- git(wt, ["status", "--porcelain", "--untracked-files=normal"]),
         base = base_of(wt),
         {:ok, ahead} <- git(wt, ["rev-list", "--count", base <> "..HEAD"]) do
      ahead = String.to_integer(ahead)

      cond do
        dirty != "" ->
          {:owed, "commit",
           "#{length(String.split(dirty, "\n", trim: true))} uncommitted change(s) in the worktree on #{branch}"}

        ahead == 0 ->
          {:ok, %{"state" => "nothing", "branch" => branch}}

        remote_sha(wt, branch) != head ->
          {:owed, "push", "#{ahead} commit(s) on #{branch} are not on the remote"}

        true ->
          case pr_for(wt, branch) do
            {:ok, pr} -> {:ok, Map.merge(%{"state" => "landed", "branch" => branch}, pr)}
            :none -> {:owed, "pr", "#{branch} is pushed and has no pull request"}
            {:error, why} -> {:owed, "pr", "the pull request could not be read: #{why}"}
          end
      end
    else
      {:error, why} -> {:owed, "commit", "the worktree could not be read: #{why}"}
    end
  end

  defp base_of(wt) do
    case git(wt, ["merge-base", "HEAD", "origin/HEAD"]) do
      {:ok, sha} ->
        sha

      _ ->
        case git(wt, ["rev-parse", "--abbrev-ref", "@{upstream}"]) do
          {:ok, up} -> up
          _ -> "HEAD"
        end
    end
  end

  defp remote_sha(wt, branch) do
    case git(wt, ["ls-remote", "origin", "refs/heads/" <> branch]) do
      {:ok, out} -> out |> String.split() |> List.first()
      _ -> nil
    end
  end

  defp pr_for(wt, branch) do
    gh = System.get_env("PLANE_GH_BIN") || "gh"

    case System.cmd(
           gh,
           [
             "pr",
             "list",
             "--head",
             branch,
             "--state",
             "all",
             "--json",
             "number,url,state",
             "--limit",
             "1"
           ],
           cd: wt,
           stderr_to_stdout: true
         ) do
      {out, 0} ->
        case Jason.decode(out) do
          {:ok, [%{"number" => n} = pr | _]} ->
            {:ok,
             %{
               "pr_number" => n,
               "pr_url" => pr["url"],
               "pr_state" => pr["state"],
               "pr_repo" => repo_of(pr["url"])
             }}

          {:ok, []} ->
            :none

          _ ->
            {:error, String.slice(out, 0, 200)}
        end

      {out, code} ->
        {:error, "gh exited #{code}: " <> String.slice(String.trim(out), 0, 200)}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp repo_of(url) when is_binary(url) do
    case Regex.run(~r{github\.com/([^/]+/[^/]+)/pull/}, url) do
      [_, r] -> r
      _ -> nil
    end
  end

  defp repo_of(_), do: nil

  defp git(wt, args) do
    case System.cmd("git", ["-C", wt | args], stderr_to_stdout: true) do
      {out, 0} ->
        {:ok, String.trim(out)}

      {out, code} ->
        {:error, "git #{hd(args)} exited #{code}: " <> String.slice(String.trim(out), 0, 200)}
    end
  end
end
