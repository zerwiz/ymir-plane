defmodule YmirCanary.Application do
  @moduledoc "The supervision tree: a supervisor for the checks. The hourly clock is started by `mix canary run`."
  use Application

  @impl true
  def start(_type, _args) do
    children = [{Task.Supervisor, name: YmirCanary.Checks}]
    Supervisor.start_link(children, strategy: :one_for_one, name: YmirCanary.Supervisor)
  end
end
