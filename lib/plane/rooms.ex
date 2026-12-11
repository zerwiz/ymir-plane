defmodule Plane.Rooms do
  @moduledoc "Reading and steering rooms: pause, resume, run now."
  import Ecto.Query
  alias Plane.Repo
  alias Plane.Rooms.{Definition, Room}

  def get(id), do: Repo.get(Room, id)

  def list do
    Repo.all(from r in Room, where: is_nil(r.removed_at), order_by: r.id)
  end

  def definition(%Room{definition: d}), do: Definition.from_stored(d)

  def pause(id, reason \\ "paused by the operator") do
    set_fields(id, paused: true, pause_reason: reason)
  end

  @doc "Resume: the failure count starts again, and the next slot is the next one after now (no backlog)."
  def resume(id, now \\ DateTime.utc_now()) do
    with %Room{} = room <- get(id) do
      d = definition(room)
      next = d.schedule && Plane.Schedule.next_after(d.schedule, now)
      set_fields(id, paused: false, pause_reason: nil, consecutive_failures: 0, next_due_at: next)
    else
      nil -> {:error, :not_found}
    end
  end

  defp set_fields(id, changes) do
    case Repo.update_all(from(r in Room, where: r.id == ^id, select: r),
           set: Keyword.put(changes, :updated_at, DateTime.utc_now())
         ) do
      {1, [room]} ->
        Phoenix.PubSub.broadcast(Plane.PubSub, "rooms", {:room, room.id})
        {:ok, room}

      _ ->
        {:error, :not_found}
    end
  end
end
