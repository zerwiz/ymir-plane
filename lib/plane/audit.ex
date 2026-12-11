defmodule Plane.Audit do
  @moduledoc """
  Did every slot of a room get exactly one thread? (plan 259 §12 phase 1's bar). A slot counts as covered by its own
  thread, or by a catch-up thread that lists it as missed.
  """
  import Ecto.Query
  alias Plane.{Repo, Rooms}
  alias Plane.Threads.Thread

  def slots(room_id, %DateTime{} = from, %DateTime{} = to) do
    with %{} = room <- Rooms.get(room_id) || {:error, :not_found},
         %{schedule: %{} = s} <- Rooms.definition(room) || {:error, :no_schedule} do
      from = Plane.Schedule.usec(from)
      to = Plane.Schedule.usec(to)

      expected =
        Plane.Schedule.slots_between(s, DateTime.add(from, -1, :microsecond), to, 100_000)

      threads =
        Repo.all(
          from t in Thread,
            where: t.room_id == ^room_id and t.trigger == "schedule",
            where: t.scheduled_for >= ^from and t.scheduled_for <= ^to
        )

      counts =
        threads
        |> Enum.flat_map(&[&1.scheduled_for | &1.missed])
        |> Enum.frequencies_by(&DateTime.to_unix(&1, :microsecond))

      key = &DateTime.to_unix(&1, :microsecond)
      missing = Enum.filter(expected, &(Map.get(counts, key.(&1), 0) == 0))
      doubled = Enum.filter(expected, &(Map.get(counts, key.(&1), 0) > 1))

      {:ok,
       %{
         room: room_id,
         from: from,
         to: to,
         expected: length(expected),
         threads: length(threads),
         missing: missing,
         doubled: doubled,
         by_state: Enum.frequencies_by(threads, & &1.state),
         verdict:
           if(missing == [] and doubled == [],
             do: "every slot once",
             else: "slots missed or doubled"
           )
       }}
    else
      %{schedule: nil} -> {:error, :no_schedule}
      e -> e
    end
  end
end
