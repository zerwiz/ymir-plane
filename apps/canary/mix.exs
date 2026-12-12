defmodule YmirCanary.MixProject do
  use Mix.Project

  # No dependencies on purpose: every seat runs this, offline-installable, with no database.
  # In the plane's umbrella it shares the build and the lock, but keeps no config of its own and loads none of the
  # plane's: `mix canary` still runs from this folder alone (Ymir's `bin/canary/canary.sh` does exactly that).
  def project do
    [
      app: :canary,
      version: "0.1.0",
      elixir: "~> 1.18",
      build_path: "../../_build",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      deps: []
    ]
  end

  def application do
    [mod: {YmirCanary.Application, []}, extra_applications: [:logger, :inets, :ssl, :crypto]]
  end
end
