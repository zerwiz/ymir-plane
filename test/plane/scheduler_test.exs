defmodule Plane.SchedulerTest do
  use Plane.HomeCase

  @tag timeout: 600_000
  test "a room every 10 minutes for 24 hours: 144 threads, none missed or doubled", %{home: home} do
    command_room(home, "tick", "*/10 * * * *", "[\"true\"]")
    t0 = utc("2026-12-12T00:00:00Z")
    Loader.load_all(DateTime.add(t0, -1, :second))

    # The scheduler's clock moves in uneven steps (5 to 75 s), as a busy machine would see it; every run is
    # drained right after the tick that opened it.
    :rand.seed(:exsss, {1, 2, 3})
    t_end = DateTime.add(t0, 24 * 3600 - 1, :second)

    Stream.unfold(t0, fn t ->
      if DateTime.compare(t, t_end) == :gt,
        do: nil,
        else: {t, DateTime.add(t, 4 + :rand.uniform(71), :second)}
    end)
    |> Enum.each(fn t ->
      Scheduler.tick(t)
      drain()
    end)

    threads = Threads.list(room: "tick", limit: 1000)
    assert length(threads) == 144
    slots = threads |> Enum.map(& &1.scheduled_for) |> Enum.sort(DateTime)
    expected = for i <- 0..143, do: DateTime.add(t0, i * 600, :second)
    assert slots == expected
    assert Enum.frequencies_by(threads, &{&1.state, &1.reason}) == %{{"archived", nil} => 144}
    assert Enum.all?(threads, &(&1.missed == []))

    assert {:ok,
            %{expected: 144, threads: 144, missing: [], doubled: [], verdict: "every slot once"}} =
             Plane.Audit.slots("tick", t0, DateTime.add(t0, 143 * 600, :second))
  end

  test "a plane down for 35 minutes opens one catch-up thread with the missed slots written in it",
       %{home: home} do
    command_room(home, "late", "*/10 * * * *", "[\"true\"]")
    Loader.load_all(utc("2026-12-12T00:05:00Z"))
    Scheduler.tick(utc("2026-12-12T00:40:00Z"))
    drain()

    [t] = Threads.list(room: "late")
    assert t.scheduled_for == utc("2026-12-12T00:40:00Z")

    assert t.missed == [
             utc("2026-12-12T00:10:00Z"),
             utc("2026-12-12T00:20:00Z"),
             utc("2026-12-12T00:30:00Z")
           ]

    assert Rooms.get("late").next_due_at == utc("2026-12-12T00:50:00Z")
    assert Enum.any?(Threads.events(t.id), &(&1.type == "slot.missed"))

    assert {:ok, %{expected: 4, threads: 1, missing: [], doubled: []}} =
             Plane.Audit.slots("late", utc("2026-12-12T00:10:00Z"), utc("2026-12-12T00:40:00Z"))
  end

  test "two ticks for the same slot open one thread" do
    home = Application.get_env(:ymir_plane, :home)
    command_room(home, "twice", "*/10 * * * *", "[\"true\"]")
    Loader.load_all(utc("2026-12-12T00:05:00Z"))
    room = Rooms.get("twice")
    assert {:ok, _} = Threads.open_slot(room, utc("2026-12-12T00:10:00Z"), "schedule")

    assert {:error, :slot_taken} =
             Threads.open_slot(room, utc("2026-12-12T00:10:00Z"), "schedule")
  end

  test "a slot due while the last thread still runs is a visible skipped_overlap thread", %{
    home: home
  } do
    command_room(home, "busy", "*/10 * * * *", "[\"true\"]")
    Loader.load_all(utc("2026-12-12T00:05:00Z"))
    Scheduler.tick(utc("2026-12-12T00:10:01Z"))
    # not drained: the first thread is still queued
    Scheduler.tick(utc("2026-12-12T00:20:01Z"))

    [second, first] = Threads.list(room: "busy")
    assert first.state == "queued"
    assert second.state == "open" and second.reason == "skipped_overlap"
    assert second.verdict =~ "still running"
  end

  test "a paused room does not fire; resume starts from the next slot after now", %{home: home} do
    command_room(home, "p", "*/10 * * * *", "[\"true\"]")
    Loader.load_all(utc("2026-12-12T00:05:00Z"))
    {:ok, _} = Rooms.pause("p")
    assert Scheduler.tick(utc("2026-12-12T00:30:00Z")) == []
    {:ok, r} = Rooms.resume("p", utc("2026-12-12T00:31:00Z"))
    assert r.next_due_at == utc("2026-12-12T00:40:00Z")
  end
end
