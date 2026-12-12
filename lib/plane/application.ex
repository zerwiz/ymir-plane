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
        {Phoenix.PubSub, name: Plane.PubSub},
        {Oban, Application.fetch_env!(:ymir_plane, Oban)}
      ] ++ http_children()

    Supervisor.start_link(children, strategy: :one_for_one, name: Plane.Supervisor)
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
