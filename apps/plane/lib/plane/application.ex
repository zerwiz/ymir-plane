defmodule Plane.Application do
  @moduledoc "The record: PostgreSQL, the announcements, and the durable job queue. A runner-only seat starts none of it."
  use Application

  @impl true
  def start(_type, _args) do
    Plane.Clock.mark_started()

    children =
      if Plane.Role.plane?() do
        [
          Plane.Repo,
          {Phoenix.PubSub, name: Plane.PubSub},
          Plane.SeatStatus,
          {Oban, Application.fetch_env!(:plane, Oban)}
        ]
      else
        []
      end

    children =
      children ++
        if(
          Plane.Role.plane?() and Plane.Records.Mirror.enabled?() and
            Plane.Role.worker?(:records),
          do: [Plane.Records.Mirror],
          else: []
        )

    Supervisor.start_link(children, strategy: :one_for_one, name: Plane.Supervisor)
  end
end
