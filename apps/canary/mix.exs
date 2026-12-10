defmodule YmirCanary.MixProject do
  use Mix.Project

  # No dependencies on purpose: every seat runs this, offline-installable, with no database.
  def project do
    [app: :ymir_canary, version: "0.1.0", elixir: "~> 1.18", deps: []]
  end

  def application do
    [mod: {YmirCanary.Application, []}, extra_applications: [:logger, :inets, :ssl, :crypto]]
  end
end
