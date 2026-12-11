import Config

config :ymir_plane, Plane.Repo,
  url:
    System.get_env("PLANE_TEST_DATABASE_URL", "ecto://ymir_plane@localhost/ymir_plane_test") <>
      (System.get_env("MIX_TEST_PARTITION") || ""),
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

config :ymir_plane, Oban, testing: :manual
config :ymir_plane, :http, enabled: false
config :logger, level: :warning
config :ymir_plane, :workers, boot: false, loops: false
config :ymir_plane, :process_mode, :group
config :ymir_plane, :sandbox, :none
config :ymir_plane, :settle_grace_ms, 100
config :ymir_plane, :workers, boot: false, loops: false, runner_loop: false
