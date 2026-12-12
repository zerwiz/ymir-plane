defmodule YmirCanary.CycleTest do
  @moduledoc """
  The three breaks of the delivery contract, each made for real and caught within ONE cycle: a killed
  arm, a stopped bridge, a dropped report road. Every door is a stand-in; nothing leaves the machine.
  """
  use ExUnit.Case, async: false

  alias YmirCanary.{Config, Cycle}

  setup do
    dir = Path.join(System.tmp_dir!(), "canary-test-#{System.unique_integer([:positive])}")
    state = Path.join(dir, "state")
    gimle = Path.join(dir, "gimle")
    File.mkdir_p!(state)
    File.mkdir_p!(gimle)

    # a real process stands for the arm holder and its session, so it can be killed
    holder = Port.open({:spawn_executable, System.find_executable("sleep")}, args: ["60"])
    {:os_pid, pid} = Port.info(holder, :os_pid)
    write_lease(state, pid, pid)

    bridge = serve(~s({"ok":true}))
    doors = serve(~s({"upstreams":{"well":{"state":"ok"}}}))
    honcho = serve(~s({"status":"ok"}))

    alerts = Path.join(dir, "alerts.log")
    notify = script(dir, "notify.sh", ~s(printf '%s\\n' "$*" >> '#{alerts}'\n))
    closed = Path.join(dir, "closed.log")
    engine = script(dir, "engine.sh", ~s(printf '%s %s\\n' "$BROKK_STATE_OVERRIDE" "$*" >> '#{closed}'\n))

    cfg =
      Config.load(
        root: dir,
        state: state,
        machine: "testseat",
        project: dir,
        gimle: gimle,
        bridge_url: url(bridge),
        doors_url: url(doors),
        honcho_url: url(honcho),
        eindri_start: eindri(dir, state, :delivers),
        engine: engine,
        notify: notify,
        home_door: script(dir, "home-door.sh", ~s(echo 'a write lands on the heart and the backup is fresh'\n)),
        git: "true",
        gh: "false",
        poll_ms: 20,
        work_timeout_ms: 2_000,
        report_timeout_ms: 2_000,
        wake_timeout_ms: 500
      )

    on_exit(fn ->
      System.cmd("kill", ["-9", to_string(pid)], stderr_to_stdout: true)
      File.rm_rf!(dir)
    end)

    %{cfg: cfg, dir: dir, state: state, gimle: gimle, alerts: alerts, closed: closed, pid: pid, bridge: bridge}
  end

  test "a healthy road is green, raises nothing, and is visible where Gimlé reads", ctx do
    result = Cycle.run(ctx.cfg, deliver: false)

    assert result.broken == nil, YmirCanary.report(result)
    refute File.exists?(ctx.alerts)
    assert %{"green" => true, "needs_you" => []} = gimle_record(ctx)
  end

  test "writes waiting in the journal are a Needs you row", ctx do
    door = script(ctx.dir, "home-down.sh", ~s|echo "3 write(s) wait in this seat's journal"; exit 1\n|)
    Cycle.run(%{ctx.cfg | home_door: door}, deliver: false)

    assert %{"green" => false, "needs_you" => [%{"link" => "home", "detail" => detail}]} = gimle_record(ctx)
    assert detail =~ "3 write(s) wait"
  end

  test "every row of the record names a catalogue entry that exists", ctx do
    Cycle.run(ctx.cfg, deliver: false)
    entries = Path.join(YmirCanary.Config.default_root(), "docs/features/_catalogue/entries")

    if not File.dir?(entries) do
      IO.puts("note: no Ymir tree at #{YmirCanary.Config.default_root()}; the catalogue rows are checked where one is")
    end

    %{"links" => links} = gimle_record(ctx)
    assert length(links) == map_size(Cycle.titles())

    for %{"link" => link, "entry" => entry} <- links, File.dir?(entries) do
      assert File.exists?(Path.join(entries, entry <> ".md")), "#{link} names #{entry}, which is not in the catalogue"
    end
  end

  test "the run cleans up its worker and records, and nothing else", ctx do
    other = Path.join(ctx.state, "someone-elses.meta")
    File.write!(other, "kept")

    Cycle.run(ctx.cfg, deliver: false)

    assert File.read!(ctx.closed) =~ ~r/^#{Regex.escape(ctx.state)} stop canary-\S+ --remove-worktree --force\n$/
    assert Path.wildcard(Path.join(ctx.state, "canary-*")) == []
    assert File.read!(other) == "kept"
  end

  test "the request is filed and shipped before the pull request is marked ready", ctx do
    {cfg, log} = brief_doors(ctx, "exit 0")

    assert {:ok, _, _} = YmirCanary.Road.brief(cfg, %{pr: "7", stamp: "1"})

    assert File.read!(Path.join(ctx.dir, "hodd/data/pr-op--repo-7/brief.md")) =~ "# Task"
    assert [begin, ship, ready] = log |> File.read!() |> String.split("\n", trim: true)
    assert begin == "sync begin"
    assert ship =~ "hodd/data/pr-op--repo-7/brief.md"
    assert ready == "gh pr ready 7 -R op/repo"
  end

  test "a brief that cannot be shipped leaves the pull request a draft", ctx do
    {cfg, log} = brief_doors(ctx, ~s([ "$1" = begin ]))

    assert {:error, why} = YmirCanary.Road.brief(cfg, %{pr: "7", stamp: "1"})
    assert why =~ "could not be shipped"
    refute File.read!(log) =~ "pr ready"
  end

  test "a killed arm is caught in one cycle and named", ctx do
    System.cmd("kill", ["-9", to_string(ctx.pid)])
    wait_gone(ctx.pid)

    result = Cycle.run(ctx.cfg, deliver: false)

    assert result.broken.link == :arm
    assert result.alerted
    assert [%{"link" => "arm"}] = gimle_record(ctx)["needs_you"]
    assert File.read!(ctx.alerts) =~ "the arm is broken on testseat"
  end

  test "an arm held with session=none is not held", ctx do
    write_lease(ctx.state, ctx.pid, "none")

    result = Cycle.run(ctx.cfg, deliver: false)

    assert result.broken.link == :arm
    assert result.broken.detail =~ "session=none"
  end

  test "a stopped bridge is caught in one cycle, and one break raises one alert", ctx do
    :gen_tcp.close(ctx.bridge.socket)

    first = Cycle.run(ctx.cfg, deliver: false)
    second = Cycle.run(ctx.cfg, deliver: false)

    assert first.broken.link == :bridge
    assert first.alerted
    assert second.broken.link == :bridge
    refute second.alerted
    assert ctx.alerts |> File.read!() |> String.split("\n", trim: true) |> length() == 1
  end

  test "a report road that says delivered and drops the line is caught at the wake queue", ctx do
    cfg = %{ctx.cfg | eindri_start: eindri(ctx.dir, ctx.state, :drops)}

    result = Cycle.run(cfg, deliver: false)

    assert result.broken.link == :wake, YmirCanary.report(result)
    assert File.read!(ctx.alerts) =~ "the helm's wake queue is broken"
  end

  test "an older clone's door that knows no --sender still seats the worker, and the sender travels", ctx do
    cfg = %{ctx.cfg | eindri_start: eindri(ctx.dir, ctx.state, :older)}

    result = Cycle.run(cfg, deliver: false)

    assert result.broken == nil, YmirCanary.report(result)
    assert File.read!(Path.join(ctx.dir, "sender.seen")) =~ "canary · testseat"
  end

  test "a report door that refuses is caught at the report", ctx do
    cfg = %{ctx.cfg | eindri_start: eindri(ctx.dir, ctx.state, :refuses)}

    result = Cycle.run(cfg, deliver: false)

    assert result.broken.link == :report, YmirCanary.report(result)
  end

  test "a rework verdict is waited through, and the timeout says what was last seen", ctx do
    cfg = %{ctx.cfg | gh: gh(ctx.dir, "bbbbbbbbbbbb", "The judge asks for rework on head `bbbbbbbbbbbb` (1 item)")}

    assert {:error, why} = YmirCanary.Road.review(%{cfg | review_timeout_ms: 200}, %{pr: "7"})
    assert why =~ "asked for rework on head bbbbbbbbbbbb"
  end

  test "an approval of the head the heart mended passes the review", ctx do
    cfg = %{ctx.cfg | gh: gh(ctx.dir, "cccccccccccc", "The judge approved head `cccccccccccc`")}

    assert {:ok, _, _} = YmirCanary.Road.review(cfg, %{pr: "7"})
  end

  test "an approval declared void does not pass", ctx do
    said = "The judge approved head `eeeeeeeeeeee`, but the verdict is **void**: its own run shows a failure"
    cfg = %{ctx.cfg | gh: gh(ctx.dir, "eeeeeeeeeeee", said)}

    assert {:error, why} = YmirCanary.Road.review(%{cfg | review_timeout_ms: 200}, %{pr: "7"})
    assert why =~ "declared void"
  end

  test "an approval of an older head does not pass", ctx do
    cfg = %{ctx.cfg | gh: gh(ctx.dir, "dddddddddddd", "The judge approved head `cccccccccccc`")}

    assert {:error, _} = YmirCanary.Road.review(%{cfg | review_timeout_ms: 200}, %{pr: "7"})
  end

  # ── stand-ins ────────────────────────────────────────────────────────────────────────────────
  defp write_lease(state, pid, session) do
    File.write!(
      Path.join(state, ".arm.lease"),
      "pid=#{pid} gen=1 mode=test session=#{session} heartbeat=#{System.os_time(:second)} state=#{state}\n"
    )
  end

  # eindri-start's stand-in: seats a "worker" that writes its file and reports as the mode says
  defp eindri(dir, state, mode) do
    send_line =
      case mode do
        :delivers -> ~s(printf 'canary-report %s\\n' "$nonce" >> '#{state}/.wake-queue'; said=yes)
        :drops -> "said=yes"
        :refuses -> "said=no"
        :older -> ~s(printf 'canary-report %s\\n' "$nonce" >> '#{state}/.wake-queue'; said=yes)
      end

    # an OLDER clone's door: it knows only --id, --project and --kind, refuses any other flag, and records
    # the sender it was handed through the environment
    strict =
      if mode == :older,
        do: ~s[for a in "$@"; do case "$a" in --sender|--role|--model) echo "error: unknown flag $a" >&2; exit 2 ;; esac; done\nprintf '%s\\n' "${YMIR_SENDER:-}" > '#{dir}/sender.seen'\n],
        else: ""

    script(dir, "eindri-#{mode}.sh", """
    #{strict}request="$1"; shift
    while [ $# -gt 0 ]; do [ "$1" = --id ] && id="$2"; shift; done
    nonce="$(printf '%s\\n' "$request" | sed -n 's/^CANARY \\([0-9-]*\\):.*/\\1/p')"
    tree='#{dir}'/tree-"$id"
    mkdir -p "$tree/.canary-work"
    printf 'worktree=%s\\n' "$tree" > '#{state}'/"$id".meta
    printf '%s\\n' "$nonce" > "$tree/.canary-work/beat.txt"
    #{send_line}
    printf '  "arm","holder","%s",""\\n' "$said" > "$tree/.canary-work/reply.out"
    """)
  end

  defp brief_doors(ctx, sync_exit) do
    log = Path.join(ctx.dir, "doors.log")
    sync = script(ctx.dir, "sync.sh", ~s(printf 'sync %s\\n' "$*" >> '#{log}'\n#{sync_exit}\n))
    gh = script(ctx.dir, "gh-ready.sh", ~s(#!/bin/sh\nprintf 'gh %s\\n' "$*" >> '#{log}'\n))
    File.chmod!(gh, 0o755)
    {%{ctx.cfg | home: ctx.dir, home_sync: sync, gh: gh, heart: nil, repo: "op/repo"}, log}
  end

  defp gh(dir, head, comment) do
    view = %{state: "OPEN", headRefOid: head, author: %{login: "op"}, comments: [%{author: %{login: "op"}, body: comment}]}
    file = Path.join(dir, "view-#{System.unique_integer([:positive])}.json")
    File.write!(file, JSON.encode!(view))
    path = script(dir, Path.basename(file, ".json") <> ".sh", "#!/bin/sh\ncat '#{file}'\n")
    File.chmod!(path, 0o755)
    path
  end

  defp script(dir, name, body) do
    path = Path.join(dir, name)
    File.write!(path, body)
    path
  end

  defp serve(body) do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)
    spawn(fn -> accept(socket, body) end)
    %{socket: socket, port: port}
  end

  defp accept(socket, body) do
    case :gen_tcp.accept(socket) do
      {:ok, client} ->
        :gen_tcp.recv(client, 0, 1_000)

        :gen_tcp.send(
          client,
          "HTTP/1.1 200 OK\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n#{body}"
        )

        :gen_tcp.close(client)
        accept(socket, body)

      {:error, _} ->
        :ok
    end
  end

  defp url(%{port: port}), do: "http://127.0.0.1:#{port}/health"

  defp gimle_record(ctx), do: ctx.gimle |> Path.join("canary-testseat.json") |> File.read!() |> JSON.decode!()

  defp wait_gone(pid, tries \\ 100) do
    case System.cmd("kill", ["-0", to_string(pid)], stderr_to_stdout: true) do
      {_, 0} when tries > 0 ->
        Process.sleep(20)
        wait_gone(pid, tries - 1)

      _ ->
        :ok
    end
  end
end
