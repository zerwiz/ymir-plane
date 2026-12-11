defmodule Plane.Application do
  @moduledoc """
  The plane's supervision tree (plan 259 §5.1). The database is the truth; PubSub only announces.
  systemd (`Restart=always`) keeps the BEAM itself up.
  """
  use Application

  @impl true
  def start(_type, _args) do
    Plane.Clock.mark_started()

    children =
      [
        Plane.Repo,
        {Phoenix.PubSub, name: Plane.PubSub}
      ] ++
        workers(:boot, [Plane.Boot]) ++
        [
          Plane.Runs.Supervisor,
          {Oban, Application.fetch_env!(:ymir_plane, Oban)}
        ] ++
        workers(:loops, [Plane.Rooms.Loader, Plane.Scheduler]) ++
        http_children()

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
