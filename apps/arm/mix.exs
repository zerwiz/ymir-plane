defmodule Arm.MixProject do
  use Mix.Project

  def project do
    [
      app: :arm,
      version: "0.2.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: [{:plane, in_umbrella: true}, {:rooms, in_umbrella: true}, {:jason, "~> 1.4"}],
      aliases: [test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]]
    ]
  end

  def application, do: [mod: {Plane.Arm.Application, []}, extra_applications: [:logger]]

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]
end
