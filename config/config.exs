import Config

config :plane, ecto_repos: [Plane.Repo]
# Each app of the umbrella runs its tests against the one database.
config :rooms, ecto_repos: [Plane.Repo]
config :runner, ecto_repos: [Plane.Repo]

config :plane, Plane.Repo, migration_timestamps: [type: :utc_datetime_usec]

# Queues follow plan 259 §5.1: runs are capped at two at once (the heart's cap, §13.2).
config :plane, Oban,
  repo: Plane.Repo,
  queues: [runs: 2, proofs: 2, notify: 1],
  plugins: [{Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 30}]

config :logger, :default_formatter, format: "$time $metadata[$level] $message\n"

import_config "#{config_env()}.exs"
config :elixir, :time_zone_database, Tz.TimeZoneDatabase
