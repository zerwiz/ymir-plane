defmodule Plane.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :ymir_plane,
      version: @version,
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      releases: [
        ymir_plane: [
          include_executables_for: [:unix],
          strip_beams: true
        ]
      ]
    ]
  end

  def application do
    [mod: {Plane.Application, []}, extra_applications: [:logger, :runtime_tools, :inets, :ssl]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ecto_sql, "~> 3.12"},
      {:postgrex, "~> 0.19"},
      {:oban, "~> 2.19"},
      {:bandit, "~> 1.6"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"},
      {:phoenix_pubsub, "~> 2.1"},
      {:crontab, "~> 1.1"},
      {:tz, "~> 0.28"},
      {:yaml_elixir, "~> 2.11"}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get", "ecto.setup"],
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end
end
