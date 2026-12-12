defmodule Plane.Rooms.Application do
  @moduledoc """
  Bilskirnir's rooms (plan 259 §5.1): the boot sweep first (anything recorded as live from before this boot is not),
  then the live command runs, the loader, the scheduler, and the HTTP door on loopback.
  """
  use Application
  alias Plane.Role

  @impl true
  def start(_type, _args) do
    children =
      if Role.plane?() do
        if(Role.worker?(:boot), do: [Plane.Boot], else: []) ++
          [Plane.Runs.Supervisor] ++
          if(Role.worker?(:loops), do: [Plane.Rooms.Loader, Plane.Scheduler], else: []) ++
          http()
      else
        []
      end

    Application.put_env(:plane, :health_extra, &Plane.Web.Api.health_extra/0)
    Supervisor.start_link(children, strategy: :one_for_one, name: Plane.Rooms.Supervisor)
  end

  defp http do
    http = Application.get_env(:plane, :http, [])

    if Keyword.get(http, :enabled, false) do
      {:ok, ip} = http |> Keyword.fetch!(:ip) |> to_charlist() |> :inet.parse_address()
      [{Bandit, plug: Plane.Web.Router, ip: ip, port: Keyword.fetch!(http, :port)}]
    else
      []
    end
  end
end
