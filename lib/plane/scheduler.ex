defmodule Plane.Scheduler do
  @moduledoc """
  Turns schedules into threads (plan 259 §5.2). Every 30 s it finds rooms whose `next_due_at` has passed and, for
  each, opens one thread for the newest due slot (older slots missed while the plane was down are written into that
  thread, not run), then moves `next_due_at` past now. The unique index on (room, slot) makes a doubled slot
  impossible, even if two ticks race.
  """
  use GenServer
  require Logger
  import Ecto.Query
  alias Plane.Repo
  alias Plane.Rooms.{Definition, Room}

  @every_ms 30_000

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    send(self(), :tick)
    {:ok, %{}}
  end

  @impl true
  def handle_info(:tick, s) do
    try do
      tick(DateTime.utc_now())
    rescue
      e -> Logger.error("plane: scheduler tick failed: #{Exception.message(e)}")
    end

    Process.send_after(
      self(),
      :tick,
      String.to_integer(System.get_env("PLANE_TICK_MS", "#{@every_ms}"))
    )

    {:noreply, s}
  end

  @doc "One pass at `now`. Returns `[{room_id, outcome}]`."
  def tick(%DateTime{} = now) do
    due =
      Repo.all(
        from r in Room,
          where:
            not r.paused and is_nil(r.removed_at) and not is_nil(r.next_due_at) and
              r.next_due_at <= ^now,
          order_by: r.id
      )

    for room <- due, do: {room.id, fire(room, now)}
  end

  defp fire(%Room{} = room, now) do
    d = Definition.from_stored(room.definition)

    case d.schedule do
      nil ->
        set_next(room.id, nil)
        :no_schedule

      schedule ->
        slots = [room.next_due_at | Plane.Schedule.slots_between(schedule, room.next_due_at, now)]
        {slot, missed} = List.pop_at(slots, -1)
        outcome = Plane.Threads.open_slot(room, slot, "schedule", missed)
        set_next(room.id, Plane.Schedule.next_after(schedule, now))
        outcome
    end
  end

  defp set_next(id, next) do
    Repo.update_all(from(r in Room, where: r.id == ^id), set: [next_due_at: next])
  end
end
