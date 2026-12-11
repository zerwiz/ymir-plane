defmodule Plane.LandedTest do
  @moduledoc "Landed, not just finished (plan 410, plan 387 rule 8): work in a worktree is done only when it has left the disk."
  use Plane.RunnerCase
  import Plug.Test

  setup %{home: home} do
    support = Path.expand("../support", __DIR__)
    remote = Path.join(home, "remote.git")
    clone = Path.join(home, "clone")
    seed = Path.join(home, "seed")

    git = fn dir, args ->
      {_, 0} = System.cmd("git", ["-C", dir | args], stderr_to_stdout: true)
    end

    File.mkdir_p!(seed)
    {_, 0} = System.cmd("git", ["init", "-q", "--bare", "-b", "main", remote])
    git.(seed, ["init", "-q", "-b", "main"])
    File.write!(Path.join(seed, "README"), "x")
    git.(seed, ["add", "README"])
    git.(seed, ["-c", "user.name=t", "-c", "user.email=t@example.org", "commit", "-qm", "init"])
    git.(seed, ["push", "-q", remote, "main"])
    {_, 0} = System.cmd("git", ["clone", "-q", remote, clone], stderr_to_stdout: true)

    env = %{
      "PLANE_PI_BIN" => Path.join(support, "fake-pi"),
      "PLANE_STATE_DIR" => Path.join(home, "state"),
      "PLANE_GH_BIN" => Path.join(support, "fake-gh"),
      "FAKE_CLONE" => clone,
      "FAKE_GH_PR" => Path.join(home, "pr.json")
    }

    for {k, v} <- env, do: System.put_env(k, v)
    Application.put_env(:plane, :catalog, Path.join(support, "fake-catalog"))
    Application.put_env(:plane, :project_target, Path.join(support, "fake-project-target"))

    on_exit(fn ->
      for {k, _} <- env, do: System.delete_env(k)
      Application.delete_env(:plane, :catalog)
      Application.delete_env(:plane, :project_target)
    end)

    {:ok, pr_file: env["FAKE_GH_PR"]}
  end

  defp run(home, id, mode) do
    room!(
      home,
      id,
      "id: #{id}\nkind: agent\nproject: example-project\nseat: { lanes: [pi], model: test/model }\nskills: [self-archive]\nretry: { delays: [] }\n",
      %{"prompt.md" => "MODE=#{mode}"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now(id)
    run_seat()
    Threads.get(t.id)
  end

  defp pr_panel(id) do
    c = conn(:get, "/api/v1/threads/#{id}/pr") |> Plane.Web.Router.call(Plane.Web.Router.init([]))
    {c.status, Jason.decode!(c.resp_body)}
  end

  test "a run that changed nothing has nothing to land", %{home: home} do
    t = run(home, "still", "done")
    assert {t.state, t.owed} == {"archived", nil}

    assert Enum.any?(
             Threads.events(t.id),
             &(&1.type == "landed" and &1.data["state"] == "nothing")
           )
  end

  test "uncommitted work is owed: commit", %{home: home} do
    t = run(home, "loose", "dirty")
    assert {t.state, t.reason, t.owed} == {"open", "proof_failed", "commit"}
    assert t.verdict =~ "landed (owed: commit"
  end

  test "a commit the remote does not have is owed: push, and the PR panel says so", %{home: home} do
    t = run(home, "local", "commit")
    assert {t.state, t.reason, t.owed} == {"open", "proof_failed", "push"}
    assert t.branch == "eindri/#{t.id}"
    assert {200, %{"state" => "none", "owed" => "push"}} = pr_panel(t.id)
  end

  test "pushed with no pull request is owed: pr", %{home: home} do
    t = run(home, "pushed", "push")
    assert {t.state, t.owed} == {"open", "pr"}
  end

  test "pushed with its pull request is landed; the thread carries the PR and the panel reads it",
       %{home: home, pr_file: f} do
    File.write!(
      f,
      ~s({"number":7,"url":"https://github.com/example-org/example-repo/pull/7","state":"OPEN"})
    )

    t = run(home, "landed", "push")

    assert {t.state, t.owed, t.pr_number, t.pr_repo} ==
             {"archived", nil, 7, "example-org/example-repo"}

    assert {200,
            %{
              "number" => 7,
              "state" => "open",
              "checks" => [%{"state" => "passing"}],
              "sealed" => false
            }} = pr_panel(t.id)
  end
end
