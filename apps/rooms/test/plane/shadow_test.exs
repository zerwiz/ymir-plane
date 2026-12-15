defmodule Plane.ShadowTest do
  use Plane.HomeCase

  setup %{home: home} do
    live = Path.join(home, "live")
    shadow = Path.join(home, "shadow")
    File.mkdir_p!(live)
    File.write!(Path.join(live, "record.json"), "live\n")
    {:ok, live: live, shadow: shadow}
  end

  defp shadow_yaml(live, shadow, seed \\ "[record.json]"),
    do: """
    shadow:
      ends: "2026-12-19"
      mounts:
        - { live: #{live}, shadow: #{shadow}, seed: #{seed} }
    """

  defp good_writer(
         home,
         shadow,
         proofs \\ "[{shadow_walls: true}, {record_changed_during_run: true}]"
       ),
       do:
         writer!(home, "w", """
         id: w
         record: #{shadow}/record.json
         proof: #{proofs}
         """)

  test "a shadow room loads; a bad shadow is refused by name", %{
    home: home,
    live: live,
    shadow: shadow
  } do
    command_room(home, "ok", "0 * * * *", "[\"true\"]", shadow_yaml(live, shadow))
    command_room(home, "noend", "0 * * * *", "[\"true\"]", "shadow: { mounts: [] }")
    command_room(home, "baddate", "0 * * * *", "[\"true\"]", "shadow: { ends: soon }")

    command_room(
      home,
      "nested",
      "0 * * * *",
      "[\"true\"]",
      shadow_yaml(live, Path.join(live, "s"))
    )

    command_room(home, "badseed", "0 * * * *", "[\"true\"]", shadow_yaml(live, shadow, "[../x]"))

    r = Loader.load_all()
    assert r.loaded == ["ok"]
    refused = Map.new(r.refused)
    assert refused["noend"] =~ "shadow.ends must be a date"
    assert refused["baddate"] =~ "shadow.ends must be a date"
    assert refused["nested"] =~ "must not hold each other"
    assert refused["badseed"] =~ "plain file name"
    assert %{shadow: %{ends: "2026-12-19"}} = Plane.Web.Wire.room(Rooms.get("ok"))
  end

  test "a shadow room's writer names its shadow record and carries shadow_walls, or the room is refused",
       %{home: home, live: live, shadow: shadow} do
    writer!(
      home,
      "livew",
      "id: livew\nrecord: #{live}/record.json\nproof: [{shadow_walls: true}]\n"
    )

    writer!(home, "nowalls", "id: nowalls\nrecord: #{shadow}/other.json\n")
    good_writer(home, shadow)

    command_room(
      home,
      "a",
      "0 * * * *",
      "[\"true\"]",
      shadow_yaml(live, shadow) <> "writer: livew"
    )

    command_room(
      home,
      "b",
      "0 * * * *",
      "[\"true\"]",
      shadow_yaml(live, shadow) <> "writer: nowalls"
    )

    command_room(home, "c", "0 * * * *", "[\"true\"]", shadow_yaml(live, shadow) <> "writer: w")

    r = Loader.load_all()
    assert r.loaded == ["c"]
    refused = Map.new(r.refused)
    assert refused["a"] =~ "must name its shadow record"
    assert refused["b"] =~ "must carry the proof shadow_walls"
  end

  test "a seat that cannot build walls opens no shadow thread and says so on Needs you",
       %{home: home, live: live, shadow: shadow} do
    Application.put_env(:plane, :shadow_walls, :none)
    on_exit(fn -> Application.delete_env(:plane, :shadow_walls) end)

    command_room(
      home,
      "nowalls",
      "0 * * * *",
      ~s(["sh", "-c", "echo written > #{live}/record.json"]),
      shadow_yaml(live, shadow)
    )

    Loader.load_all()
    assert {:error, {:shadow_unwalled, why}} = Threads.run_now("nowalls")
    assert why =~ "walls are turned off"
    assert Threads.list(room: "nowalls") == []

    assert Enum.any?(
             Plane.Web.Wire.needs(),
             &(&1.kind == "shadow_unwalled" and &1.room_id == "nowalls" and
                 &1.sentence =~ "walls are turned off")
           )

    assert File.read!(Path.join(live, "record.json")) == "live\n"
  end

  test "a shadow room with no mounts needs no walls: a refused bwrap never crashes it", %{home: home} do
    bin = Path.join(home, "nowallbin")
    File.mkdir_p!(bin)
    fake = Path.join(bin, "bwrap")
    File.write!(fake, "#!/bin/sh\necho 'bwrap: setting up uid map: Permission denied' >&2\nexit 1\n")
    File.chmod!(fake, 0o755)
    path = System.get_env("PATH")
    System.put_env("PATH", bin <> ":" <> path)
    Application.put_env(:plane, :shadow_walls, :bwrap)
    :persistent_term.erase({Plane.Shadow, :probe})

    on_exit(fn ->
      System.put_env("PATH", path)
      Application.delete_env(:plane, :shadow_walls)
      :persistent_term.erase({Plane.Shadow, :probe})
    end)

    command_room(home, "nomounts", "0 * * * *", "[\"true\"]", "shadow: { ends: \"2026-12-19\" }")
    Loader.load_all()
    {:ok, t} = Threads.run_now("nomounts")
    drain()
    assert %{state: "archived"} = Threads.get(t.id)
  end

  test "the scheduler gives a shadow room no work while its walls cannot be built",
       %{home: home, live: live, shadow: shadow} do
    Application.put_env(:plane, :shadow_walls, :none)
    on_exit(fn -> Application.delete_env(:plane, :shadow_walls) end)

    command_room(
      home,
      "sched",
      "*/10 * * * *",
      ~s(["sh", "-c", "echo written > #{live}/record.json"]),
      shadow_yaml(live, shadow)
    )

    Loader.load_all(utc("2026-12-12T00:05:00Z"))
    Scheduler.tick(utc("2026-12-12T00:10:01Z"))
    assert Threads.list(room: "sched") == []
    assert Rooms.get("sched").next_due_at == utc("2026-12-12T00:20:00Z")

    assert Enum.any?(
             Plane.Web.Wire.needs(),
             &(&1.kind == "shadow_unwalled" and &1.room_id == "sched")
           )

    assert File.read!(Path.join(live, "record.json")) == "live\n"
  end

  test "bwrap that is installed but refused (user namespaces restricted) refuses the work and says so on Needs you",
       %{home: home, live: live, shadow: shadow} do
    bin = Path.join(home, "fakebin")
    File.mkdir_p!(bin)
    fake = Path.join(bin, "bwrap")

    File.write!(
      fake,
      "#!/bin/sh\necho 'bwrap: setting up uid map: Permission denied' >&2\nexit 1\n"
    )

    File.chmod!(fake, 0o755)
    path = System.get_env("PATH")
    System.put_env("PATH", bin <> ":" <> path)
    Application.put_env(:plane, :shadow_walls, :bwrap)
    :persistent_term.erase({Plane.Shadow, :probe})

    on_exit(fn ->
      System.put_env("PATH", path)
      Application.delete_env(:plane, :shadow_walls)
      :persistent_term.erase({Plane.Shadow, :probe})
    end)

    command_room(
      home,
      "refused",
      "0 * * * *",
      ~s(["sh", "-c", "echo written > #{live}/record.json"]),
      shadow_yaml(live, shadow)
    )

    Loader.load_all()
    assert {:error, {:shadow_unwalled, why}} = Threads.run_now("refused")
    assert why =~ "uid map"
    assert Threads.list(room: "refused") == []

    assert Enum.any?(
             Plane.Web.Wire.needs(),
             &(&1.kind == "shadow_unwalled" and &1.room_id == "refused" and
                 &1.sentence =~ "uid map")
           )

    assert File.read!(Path.join(live, "record.json")) == "live\n"
  end

  test "a command room with a writer is proven by its proofs, not by exit 0 alone", %{home: home} do
    record = Path.join(home, "plain.txt")
    File.write!(record, "same\n")
    writer!(home, "pw", "id: pw\nrecord: #{record}\nproof: [{record_changed_during_run: true}]\n")
    command_room(home, "quiet", "0 * * * *", "[\"true\"]", "writer: pw")
    Loader.load_all()
    {:ok, t} = Threads.run_now("quiet")
    drain()
    assert %{state: "open", reason: "proof_failed"} = Threads.get(t.id)
  end

  @tag :bwrap
  test "in shadow the room's own paths land in the shadow: the live record is never written, the last result is kept",
       %{home: home, live: live, shadow: shadow} do
    if System.find_executable("bwrap") == nil, do: flunk("bwrap is not installed")
    Application.put_env(:plane, :shadow_walls, :bwrap)
    :persistent_term.erase({Plane.Shadow, :probe})

    probe =
      Path.join(System.user_home!(), ".plane-shadow-probe-#{System.unique_integer([:positive])}")

    System.put_env("SHADOW_PROBE", probe)

    on_exit(fn ->
      Application.delete_env(:plane, :shadow_walls)
      System.delete_env("SHADOW_PROBE")
      File.rm(probe)
    end)

    good_writer(home, shadow)

    command_room(
      home,
      "walled",
      "0 * * * *",
      ~s(["sh", "-c", "cat #{live}/record.json; echo \\"run $PLANE_RUN_ID\\" >> #{live}/record.json; if touch \\"$SHADOW_PROBE\\" 2>/dev/null; then echo probe=written; else echo probe=refused; fi"]),
      shadow_yaml(live, shadow) <> "writer: w"
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now("walled")
    drain()
    t = Threads.get(t.id)
    events = Threads.events(t.id)

    assert t.state == "archived", inspect(Enum.map(events, &{&1.type, &1.data["summary"]}))
    # the run saw the seed, and wrote where it believes the live record is
    out =
      events |> Enum.filter(&(&1.type == "command.output")) |> Enum.map_join(& &1.data["text"])

    assert out =~ "live\n"
    assert out =~ "probe=refused"
    refute File.exists?(probe)
    assert File.read!(Path.join(live, "record.json")) == "live\n"
    assert File.read!(Path.join(shadow, "record.json")) =~ "run "

    assert Enum.any?(
             events,
             &(&1.type == "shadow" and &1.data["summary"] =~ "SHADOW until 2026-12-19")
           )

    assert Enum.count(events, &(&1.type == "proof.result" and &1.data["ok"])) == 2

    # The next run is seeded from live again; what the last run left is kept beside it.
    {:ok, t2} = Threads.run_now("walled")
    drain()
    assert %{state: "archived"} = Threads.get(t2.id)
    [kept] = File.ls!(Path.join(shadow, ".history"))
    assert kept =~ "-record.json"
    assert File.read!(Path.join([shadow, ".history", kept])) =~ "run "
    assert File.read!(Path.join(live, "record.json")) == "live\n"
  end
end
