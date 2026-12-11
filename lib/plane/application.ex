defmodule Plane.Application do
  @moduledoc """
  The plane's supervision tree (plan 259 §5.1). The database is the truth; PubSub only announces.
  systemd (`Restart=always`) keeps the BEAM itself up.
  """
  use Application

  @impl true
  def start(_type, _args) do
    Plane.Clock.mark_started()

    role = Plane.Runner.role()

    plane =
      if role in [:plane, :both] do
        [Plane.Repo, {Phoenix.PubSub, name: Plane.PubSub}] ++
          workers(:boot, [Plane.Boot]) ++
          [Plane.Runs.Supervisor, {Oban, Application.fetch_env!(:ymir_plane, Oban)}] ++
          workers(:loops, [Plane.Rooms.Loader, Plane.Scheduler])
      else
        [Plane.Runs.Supervisor]
      end

    runner =
      if Plane.Runner.enabled?() do
        [{Task.Supervisor, name: Plane.Runner.Tasks}] ++
          if(role == :runner, do: [Plane.Runner.Outbox], else: []) ++
          workers(:runner_loop, [Plane.Runner.Loop])
      else
        []
      end

    children = plane ++ runner ++ if(role in [:plane, :both], do: http_children(), else: [])

    Application.put_env(:ymir_plane, :health_extra, &Plane.Web.Api.health_extra/0)
    Supervisor.start_link(children, strategy: :one_for_one, name: Plane.Supervisor)
  end

  # The boot sweep and the loops are off in tests, which drive them by hand.
  defp workers(key, children) do
    if Keyword.get(Application.get_env(:ymir_plane, :workers, []), key, true),
      do: children,
      else: []
  end

  defp http_children do
    http = Application.get_env(:ymir_plane, :http, [])

    if Keyword.get(http, :enabled, false) do
      {:ok, ip} = http |> Keyword.fetch!(:ip) |> to_charlist() |> :inet.parse_address()
      [{Bandit, plug: Plane.Web.Router, ip: ip, port: Keyword.fetch!(http, :port)}]
    else
      []
    end
  end
end
