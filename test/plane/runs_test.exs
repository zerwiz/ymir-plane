defmodule Plane.RunsTest do
  use Plane.HomeCase

  test "exit 0 archives the thread, with the output kept as events", %{home: home} do
    command_room(home, "ok", "0 * * * *", ~s(["sh", "-c", "echo hello from the room"]))
    Loader.load_all()
    {:ok, t} = Threads.run_now("ok")
    drain()
    t = Threads.get(t.id)
    assert t.state == "archived"
    assert [%{exit_code: 0, outcome: "proven"}] = Threads.runs(t.id)

    assert Enum.any?(
             Threads.events(t.id),
             &(&1.type == "command.output" and &1.data["text"] =~ "hello from the room")
           )

    assert Rooms.get("ok").last_success_at
  end

  test "a failing run retries after 30 s and 60 s; the third failure opens the thread and pauses the room",
       %{home: home} do
    command_room(home, "bad", "0 * * * *", ~s(["sh", "-c", "echo broken; exit 3"]))
    Loader.load_all()
    {:ok, t} = Threads.run_now("bad")

    # First run, alone, to read the retry's delay.
    Oban.drain_queue(queue: :runs)
    assert Threads.get(t.id).state == "queued"
    [job] = Repo.all(from j in Oban.Job, where: j.state == "scheduled")
    assert_in_delta DateTime.diff(j_at(job), DateTime.utc_now()), 30, 3

    drain()
    t = Threads.get(t.id)
    assert t.state == "open"
    assert t.reason == "crash"
    assert t.verdict =~ "exited with code 3"
    assert Enum.map(Threads.runs(t.id), & &1.attempt) == [1, 2, 3]
    room = Rooms.get("bad")
    assert room.paused
    assert room.pause_reason =~ "3 failed runs in a row"
  end

  test "a later success does not close an earlier failure", %{home: home} do
    command_room(
      home,
      "flaky",
      "0 * * * *",
      ~s(["sh", "-c", "test -f ok || exit 1"]),
      "retry: { delays: [], pause_after: 5 }"
    )

    Loader.load_all()
    {:ok, t1} = Threads.run_now("flaky")
    drain()
    File.write!(Path.join([home, "bilskirnir/rooms/flaky/ok"]), "")
    {:ok, t2} = Threads.run_now("flaky")
    drain()
    assert Threads.get(t1.id).state == "open"
    assert Threads.get(t2.id).state == "archived"
  end

  test "a run past its time limit is stopped and opens as timeout", %{home: home} do
    command_room(
      home,
      "slow",
      "0 * * * *",
      ~s(["sleep", "30"]),
      "timeout: 1s\nretry: { delays: [], pause_after: 3 }"
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("slow")
    {us, _} = :timer.tc(fn -> drain() end)
    assert us < 10_000_000
    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"open", "timeout"}
    [run] = Threads.runs(t.id)
    refute os_alive?(run.os_pid)
  end

  test "a command that cannot start opens as spawn_failed, with no retry", %{home: home} do
    command_room(home, "nope", "0 * * * *", ~s(["/no/such/program"]))
    Loader.load_all()
    {:ok, t} = Threads.run_now("nope")
    drain()
    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"open", "spawn_failed"}
  end

  test "run now is refused while the room has a live thread", %{home: home} do
    command_room(home, "one", "0 * * * *", ~s(["true"]))
    Loader.load_all()
    {:ok, _} = Threads.run_now("one")
    assert {:error, :busy} = Threads.run_now("one")
  end

  test "an agent room has no lane yet: its thread opens as not_supported", %{home: home} do
    room!(home, "mind", "id: mind\nkind: agent\nschedule: { cron: \"0 * * * *\" }\n", %{
      "prompt.md" => "Say hello."
    })

    Loader.load_all()
    {:ok, t} = Threads.run_now("mind")
    drain()
    assert %{state: "open", reason: "not_supported"} = Threads.get(t.id)
  end

  test "the plane's restart: a live run is closed and its thread opens as plane_restart", %{
    home: home
  } do
    command_room(home, "cut", "0 * * * *", ~s(["sleep", "60"]))
    Loader.load_all()
    {:ok, t} = Threads.run_now("cut")

    # Start the run as the job would, with a real process, then let the "plane" vanish without settling it.
    {:ok, _t, run} = Threads.start_run(t.id, %{lane: "command"})

    port =
      Port.open({:spawn_executable, System.find_executable("setsid")}, [
        :binary,
        args: ["--wait", "sleep", "60"]
      ])

    {:os_pid, os_pid} = Port.info(port, :os_pid)
    Threads.note_run(run, os_pid: os_pid)
    Process.sleep(100)

    %{threads: [id], runs: 1, jobs_cancelled: _} = Plane.Boot.sweep()
    assert id == t.id
    t = Threads.get(t.id)
    assert {t.state, t.reason} == {"open", "plane_restart"}
    assert t.verdict =~ "The plane stopped"
    assert [%{outcome: "plane_restart", ended_at: %DateTime{}}] = Threads.runs(t.id)
    Process.sleep(100)
    refute os_alive?(os_pid)
  end

  test "retry reopens an open thread as a new run; dismiss records who", %{home: home} do
    command_room(
      home,
      "r",
      "0 * * * *",
      ~s(["sh", "-c", "exit 1"]),
      "retry: { delays: [], pause_after: 9 }"
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("r")
    drain()
    assert {:ok, %{state: "queued"}} = Threads.retry(t.id)
    drain()
    assert Enum.map(Threads.runs(t.id), & &1.attempt) == [1, 2]

    assert {:ok, %{state: "archived", dismissed_by: "the operator"}} =
             Threads.dismiss(t.id, "the operator")

    assert {:error, {:not_open, "archived"}} = Threads.dismiss(t.id, "the operator")
  end

  test "an event resent with the same request id is stored once; secrets are masked", %{
    home: home
  } do
    command_room(home, "e", "0 * * * *", ~s(["true"]))
    Loader.load_all()
    {:ok, t} = Threads.run_now("e")
    tok = "gh" <> "p_" <> String.duplicate("a1B2", 9)

    {:ok, e1} =
      Threads.event(t.id, nil, "agent.message", %{"text" => "token=#{tok} done"}, "req-1")

    {:ok, e2} = Threads.event(t.id, nil, "agent.message", %{"text" => "again"}, "req-1")
    assert e1.id == e2.id
    refute e1.data["text"] =~ tok
    assert e1.data["text"] =~ "[masked]"
  end

  defp j_at(job), do: job.scheduled_at

  defp os_alive?(pid) when is_integer(pid),
    do: match?({_, 0}, System.cmd("kill", ["-0", "#{pid}"], stderr_to_stdout: true))

  defp os_alive?(_), do: false
end
