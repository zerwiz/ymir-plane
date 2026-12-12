defmodule Plane.LoaderTest do
  use Plane.HomeCase

  test "good rooms load; a broken room is refused by name and the rest still load", %{home: home} do
    command_room(home, "good", "*/10 * * * *", "[\"true\"]")
    room!(home, "badkind", "id: badkind\nkind: wizard\n")
    room!(home, "wrongid", "id: other\nkind: command\ncommand: true\n")
    command_room(home, "badcron", "every day", "[\"true\"]")
    room!(home, "noprompt", "id: noprompt\nkind: agent\n")

    r = Loader.load_all()
    assert r.loaded == ["good"]
    refused = Map.new(r.refused)
    assert refused["badkind"] =~ "kind must be"
    assert refused["wrongid"] =~ "must equal its folder"
    assert refused["badcron"] =~ "bad cron"
    assert refused["noprompt"] =~ "cannot read the prompt"
    assert %{next_due_at: %DateTime{}} = Rooms.get("good")
  end

  test "projects and seats come from the home's registries, never a second list", %{home: home} do
    command_room(
      home,
      "ok",
      "0 * * * *",
      "[\"true\"]",
      "project: example-project\nseat: { machine: seat-a }"
    )

    command_room(home, "badproj", "0 * * * *", "[\"true\"]", "project: not-a-project")
    command_room(home, "badseat", "0 * * * *", "[\"true\"]", "seat: { machine: nowhere }")

    r = Loader.load_all()
    assert r.loaded == ["ok"]
    refused = Map.new(r.refused)
    assert refused["badproj"] =~ "project registry"
    assert refused["badseat"] =~ "fleet registry"
    assert %{project_id: "example-project", seat: "seat-a"} = Rooms.get("ok")
  end

  test "one writer per record, one room per writer", %{home: home} do
    writer!(home, "w1", "id: w1\nrecord: /tmp/plane-test/record.json\n")
    writer!(home, "w2", "id: w2\nrecord: /tmp/plane-test/record.json\n")
    command_room(home, "a", "0 * * * *", "[\"true\"]", "writer: w1")
    command_room(home, "b", "0 * * * *", "[\"true\"]", "writer: w1")

    r = Loader.load_all()
    refused = Map.new(r.refused)
    assert refused["writer:w2"] =~ "already claimed by writer w1"
    assert refused["b"] =~ "already belongs to room a"
    assert "a" in r.loaded
    assert Repo.get(Plane.Rooms.Writer, "w1").room_id == "a"
  end

  test "a room whose file is gone stops firing; its threads stay", %{home: home} do
    dir = command_room(home, "gone", "*/10 * * * *", "[\"true\"]")
    Loader.load_all(utc("2026-12-12T00:00:00Z"))
    {:ok, _} = Threads.run_now("gone")
    File.rm_rf!(dir)

    assert %{removed: ["gone"]} = Loader.load_all()
    assert Rooms.get("gone").removed_at
    assert Scheduler.tick(utc("2026-12-13T00:00:00Z")) == []
    assert length(Threads.list(room: "gone")) == 1
  end

  test "a changed schedule moves the next slot; an unchanged one keeps it", %{home: home} do
    command_room(home, "c", "0 * * * *", "[\"true\"]")
    Loader.load_all(utc("2026-12-12T00:30:00Z"))
    assert Rooms.get("c").next_due_at == utc("2026-12-12T01:00:00Z")
    Loader.load_all(utc("2026-12-12T00:40:00Z"))
    assert Rooms.get("c").next_due_at == utc("2026-12-12T01:00:00Z")
    command_room(home, "c", "*/15 * * * *", "[\"true\"]")
    Loader.load_all(utc("2026-12-12T00:40:00Z"))
    assert Rooms.get("c").next_due_at == utc("2026-12-12T00:45:00Z")
  end
end
