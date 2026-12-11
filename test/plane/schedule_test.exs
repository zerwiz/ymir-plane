defmodule Plane.ScheduleTest do
  use ExUnit.Case, async: true
  alias Plane.Schedule

  defp utc(s), do: s |> DateTime.from_iso8601() |> elem(1) |> Plane.Schedule.usec()

  test "the next slot is strictly after the given time" do
    {:ok, s} = Schedule.parse("*/10 * * * *")
    assert Schedule.next_after(s, utc("2026-12-11T10:10:00Z")) == utc("2026-12-11T10:20:00Z")
    assert Schedule.next_after(s, utc("2026-12-11T10:09:59Z")) == utc("2026-12-11T10:10:00Z")
  end

  test "a cron is read in its zone, across daylight saving" do
    {:ok, s} = Schedule.parse("0 6 * * *", "Europe/Stockholm")
    # winter: UTC+1; summer: UTC+2
    assert Schedule.next_after(s, utc("2026-12-11T00:00:00Z")) == utc("2026-12-11T05:00:00Z")
    assert Schedule.next_after(s, utc("2026-07-01T00:00:00Z")) == utc("2026-07-01T04:00:00Z")
  end

  test "a local time inside the spring gap runs once, just after it; a doubled autumn hour runs once" do
    {:ok, s} = Schedule.parse("30 2 * * *", "Europe/Stockholm")
    assert Schedule.next_after(s, utc("2026-03-28T12:00:00Z")) == utc("2026-03-29T01:00:00Z")
    slots = Schedule.slots_between(s, utc("2026-10-24T12:00:00Z"), utc("2026-10-25T12:00:00Z"))
    assert length(slots) == 1
  end

  test "slots between two times, oldest first" do
    {:ok, s} = Schedule.parse("*/10 * * * *")

    assert Schedule.slots_between(s, utc("2026-12-11T10:00:00Z"), utc("2026-12-11T10:35:00Z")) ==
             [
               utc("2026-12-11T10:10:00Z"),
               utc("2026-12-11T10:20:00Z"),
               utc("2026-12-11T10:30:00Z")
             ]
  end

  test "a bad cron or zone is refused with words" do
    assert {:error, "bad cron" <> _} = Schedule.parse("every tuesday")
    assert {:error, "unknown time zone" <> _} = Schedule.parse("* * * * *", "Mars/Olympus")
  end
end
