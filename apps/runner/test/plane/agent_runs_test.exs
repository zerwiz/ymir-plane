defmodule Plane.AgentRunsTest do
  use Plane.RunnerCase

  setup %{home: home} do
    support = Path.expand("../support", __DIR__)
    System.put_env("PLANE_PI_BIN", Path.join(support, "fake-pi"))
    System.put_env("PLANE_STATE_DIR", Path.join(home, "state"))
    Application.put_env(:plane, :catalog, Path.join(support, "fake-catalog"))
    record = Path.join(home, "record.txt")
    File.write!(record, "old\n")
    System.put_env("FAKE_RECORD", record)

    on_exit(fn ->
      for v <- ~w(PLANE_PI_BIN PLANE_STATE_DIR FAKE_RECORD), do: System.delete_env(v)
      Application.delete_env(:plane, :catalog)
    end)

    {:ok, record: record}
  end

  defp agent_room(home, id, mode, extra \\ "") do
    room!(
      home,
      id,
      """
      id: #{id}
      kind: agent
      seat: { lanes: [pi], model: test/model, timeout: 20s }
      skills: [self-archive]
      retry: { delays: [], pause_after: 9 }
      #{extra}
      """,
      %{"prompt.md" => "Do the work. MODE=#{mode}\n"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now(id)
    run_seat()
    Threads.get(t.id)
  end

  test "success archives: the agent said done, the harness settled cleanly", %{home: home} do
    t = agent_room(home, "ok", "done")
    assert {t.state, t.reason} == {"archived", nil}
    assert t.verdict =~ "did the thing"
    [run] = Threads.runs(t.id)
    assert {run.lane, run.harness, run.model} == {"pi", "pi", "test/model"}
    assert {run.tokens_in, run.tokens_out} == {120, 30}
    types = Threads.events(t.id) |> Enum.map(& &1.type)

    for ty <- ~w(run.prepared tool.call tool.result agent.message agent.settled verdict),
        do: assert(ty in types)
  end

  test "a provider error that pi's own retry got past does not fail the run", %{home: home} do
    t = agent_room(home, "retried", "retried")
    assert {t.state, t.reason} == {"archived", nil}
  end

  test "a thread with a project works in a Yggdrasil worktree on eindri/<thread id>", %{
    home: home
  } do
    clone = Path.join(home, "clone")
    File.mkdir_p!(clone)
    git = fn args -> {_, 0} = System.cmd("git", ["-C", clone | args], stderr_to_stdout: true) end
    git.(["init", "-q", "-b", "main"])
    File.write!(Path.join(clone, "README"), "x")
    git.(["add", "README"])
    git.(["-c", "user.name=t", "-c", "user.email=t@example.org", "commit", "-qm", "init"])
    System.put_env("FAKE_CLONE", clone)

    Application.put_env(
      :plane,
      :project_target,
      Path.expand("../support/fake-project-target", __DIR__)
    )

    on_exit(fn ->
      System.delete_env("FAKE_CLONE")
      Application.delete_env(:plane, :project_target)
    end)

    t = agent_room(home, "builder", "commit", "project: example-project")
    assert {t.state, t.reason} == {"archived", nil}
    assert t.verdict =~ "committed on eindri/#{t.id}"
    {log, 0} = System.cmd("git", ["-C", clone, "log", "--oneline", "eindri/#{t.id}"])
    assert log =~ "run"
    prepared = Enum.find(Threads.events(t.id), &(&1.type == "run.prepared"))
    assert prepared.data["workspace"]["branch"] == "eindri/#{t.id}"
  end

  test "the Claude Code lane: a room may name it; its done is judged like any other", %{
    home: home
  } do
    System.put_env("PLANE_CLAUDE_BIN", Path.expand("../support/fake-claude", __DIR__))
    on_exit(fn -> System.delete_env("PLANE_CLAUDE_BIN") end)

    room!(
      home,
      "byclaude",
      "id: byclaude\nkind: agent\nseat: { lanes: [claude-code], model: anthropic/claude-test }\nretry: { delays: [] }\n",
      %{"prompt.md" => "MODE=done"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("byclaude")
    run_seat()
    t = Threads.get(t.id)
    assert {t.state, t.verdict} == {"archived", "Done: claude did it"}
    [run] = Threads.runs(t.id)

    assert {run.lane, run.harness, run.tokens_in, run.tokens_out} ==
             {"claude-code", "claude-code", 250, 40}

    assert Enum.any?(
             Threads.events(t.id),
             &(&1.type == "tool.call" and &1.data["tool"] == "Bash")
           )

    room!(
      home,
      "claudelimit",
      "id: claudelimit\nkind: agent\nseat: { lanes: [claude-code], model: anthropic/claude-test }\nretry: { delays: [] }\n",
      %{"prompt.md" => "MODE=limit"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("claudelimit")
    run_seat()
    assert %{state: "queued", reason: "lane_limit", not_before: %DateTime{}} = Threads.get(t.id)
  end

  test "a killed harness opens as crash", %{home: home} do
    t = agent_room(home, "dies", "die")
    assert {t.state, t.reason} == {"open", "crash"}
    assert t.verdict =~ "exited with code 3"
  end

  test "an exit with no word opens as no_verdict", %{home: home} do
    t = agent_room(home, "quiet", "silent")
    assert {t.state, t.reason} == {"open", "no_verdict"}
  end

  test "the agent's own failure opens as agent_reported", %{home: home} do
    t = agent_room(home, "failing", "fail")
    assert {t.state, t.reason} == {"open", "agent_reported"}
    assert t.verdict =~ "the source was down"
  end

  test "a false done stays open as proof_failed; a true one archives", %{
    home: home,
    record: record
  } do
    writer!(home, "w", """
    id: w
    record: #{record}
    proof:
      - record_changed_during_run: true
      - tool_output_contains: console-news-ok
    """)

    t = agent_room(home, "liar", "falsedone", "writer: w")
    assert {t.state, t.reason} == {"open", "proof_failed"}
    assert t.verdict =~ "record_changed_during_run"

    File.rm_rf!(Path.join([home, "bilskirnir/rooms/liar"]))
    t = agent_room(home, "honest", "write", "writer: w")
    assert {t.state, t.reason} == {"archived", nil}
    assert Enum.count(Threads.events(t.id), &(&1.type == "proof.result" and &1.data["ok"])) == 2
  end

  test "the agent's own fail outranks a provider error that came after it", %{home: home} do
    t = agent_room(home, "gaveup", "failthenerror")
    assert {t.state, t.reason} == {"open", "agent_reported"}
  end

  test "a provider at its limit costs a delay, not the run: the thread waits on its own clock", %{
    home: home
  } do
    t = agent_room(home, "limited", "limit")
    assert {t.state, t.reason} == {"queued", "lane_limit"}
    assert DateTime.diff(t.not_before, DateTime.utc_now()) in 55..95
    assert Enum.any?(Threads.events(t.id), &(&1.type == "limit.wait"))
  end

  test "a model the catalogue does not list is refused before any harness starts", %{home: home} do
    room!(
      home,
      "badmodel",
      "id: badmodel\nkind: agent\nseat: { lanes: [pi], model: nobody/nothing }\nretry: { delays: [] }\n",
      %{"prompt.md" => "x"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("badmodel")
    run_seat()
    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"open", "lane_down"}
    assert t.verdict =~ "not in the catalogue"
    assert [%{os_pid: nil}] = Threads.runs(t.id)
  end

  test "a run past its limit is stopped and opens as timeout", %{home: home} do
    room!(
      home,
      "slowmind",
      "id: slowmind\nkind: agent\nseat: { lanes: [pi], model: test/model, timeout: 1s }\nretry: { delays: [] }\n",
      %{
        "prompt.md" => "MODE=sleep"
      }
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("slowmind")
    run_seat()
    assert %{state: "open", reason: "timeout"} = Threads.get(t.id)
  end

  @tag :bwrap
  test "inside bwrap the real home is hidden: a write there lands in scratch, a secret cannot be read",
       %{home: home} do
    if System.find_executable("bwrap") == nil, do: flunk("bwrap is not installed")
    Application.put_env(:plane, :sandbox, :bwrap)
    # The probes live in the real home, where a run must not reach.
    probe =
      Path.join(System.user_home!(), ".plane-wall-probe-#{System.unique_integer([:positive])}")

    secret =
      Path.join(System.user_home!(), ".plane-wall-secret-#{System.unique_integer([:positive])}")

    File.write!(secret, "x")
    System.put_env("WALL_PROBE", probe)
    System.put_env("WALL_SECRET", secret)

    # The stand-in harness lives under the real home too; the walls must still let the harness itself start.
    System.put_env(
      "PLANE_SANDBOX_RO",
      Path.expand("../..", __DIR__) <> ":" <> Path.join(System.user_home!(), ".local")
    )

    on_exit(fn ->
      Application.put_env(:plane, :sandbox, :none)
      File.rm(secret)
      File.rm(probe)
      for v <- ~w(WALL_PROBE WALL_SECRET PLANE_SANDBOX_RO), do: System.delete_env(v)
    end)

    t = agent_room(home, "walled", "walls")

    assert t.state == "archived",
           inspect(Threads.events(t.id) |> Enum.map(&{&1.type, &1.data["summary"]}))

    assert t.verdict =~ "work=writable"
    assert t.verdict =~ "secret=hidden"
    refute File.exists?(probe)
  end

  defp walls_on(on_exit_fun) do
    if System.find_executable("bwrap") == nil, do: flunk("bwrap is not installed")
    Application.put_env(:plane, :sandbox, :bwrap)

    System.put_env(
      "PLANE_SANDBOX_RO",
      Path.expand("../..", __DIR__) <> ":" <> Path.join(System.user_home!(), ".local")
    )

    on_exit_fun.(fn ->
      Application.put_env(:plane, :sandbox, :none)
      System.delete_env("PLANE_SANDBOX_RO")
    end)
  end

  @tag :bwrap
  test "a room in shadow writes its own paths into the shadow: the live record is never touched",
       %{home: home} do
    walls_on(&on_exit/1)
    live = Path.join(home, "live")
    shadow = Path.join(home, "shadow")
    File.mkdir_p!(live)
    File.write!(Path.join(live, "record.txt"), "live\n")
    System.put_env("FAKE_RECORD", Path.join(live, "record.txt"))

    writer!(home, "sw", """
    id: sw
    record: #{shadow}/record.txt
    proof: [{shadow_walls: true}, {record_changed_during_run: true}]
    """)

    t =
      agent_room(home, "inshadow", "write", """
      writer: sw
      shadow:
        ends: "2026-12-19"
        mounts: [{ live: #{live}, shadow: #{shadow}, seed: [record.txt] }]
      """)

    events = Threads.events(t.id)
    assert t.state == "archived", inspect(Enum.map(events, &{&1.type, &1.data["summary"]}))
    assert File.read!(Path.join(live, "record.txt")) == "live\n"
    assert File.read!(Path.join(shadow, "record.txt")) =~ "new "
    assert Enum.any?(events, &(&1.type == "shadow"))

    assert Enum.find(events, &(&1.type == "proof.result" and &1.data["name"] == "shadow_walls")).data[
             "ok"
           ]
  end

  test "a room in shadow on a seat without walls never runs: it opens as shadow_unwalled",
       %{home: home} do
    live = Path.join(home, "live")
    File.mkdir_p!(live)
    File.write!(Path.join(live, "record.txt"), "live\n")
    System.put_env("FAKE_RECORD", Path.join(live, "record.txt"))

    t =
      agent_room(home, "unwalled", "write", """
      shadow:
        ends: "2026-12-19"
        mounts: [{ live: #{live}, shadow: #{home}/shadow }]
      """)

    assert {t.state, t.reason} == {"open", "shadow_unwalled"}
    assert File.read!(Path.join(live, "record.txt")) == "live\n"
  end

  @tag :bwrap
  test "a room's read folders are shown read-only inside the walls", %{home: home} do
    walls_on(&on_exit/1)

    # The real home is hidden in the walls; a folder there that the room names under read is shown again.
    dir =
      Path.join(System.user_home!(), ".plane-read-probe-#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "f"), "shown")
    System.put_env("READ_FILE", Path.join(dir, "f"))

    on_exit(fn ->
      File.rm_rf!(dir)
      System.delete_env("READ_FILE")
    end)

    t = agent_room(home, "reader", "readonly", "read: [#{dir}]")
    assert t.state == "archived"
    assert t.verdict =~ "read=shown write=refused"
  end
end
