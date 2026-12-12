import Config

config :plane, Plane.Repo,
  url:
    System.get_env("PLANE_TEST_DATABASE_URL", "ecto://ymir_plane@localhost/ymir_plane_test") <>
      (System.get_env("MIX_TEST_PARTITION") || ""),
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

config :plane, Oban, testing: :manual
config :plane, :http, enabled: false
config :logger, level: :warning
config :plane, :workers, boot: false, loops: false
config :plane, :process_mode, :group
config :plane, :sandbox, :none
config :plane, :settle_grace_ms, 100
config :plane, :workers, boot: false, loops: false, runner_loop: false, arm: false, records: false

# The home's permissions file is never read by a test: a stand-in door answers "no file" unless a test gives one.
config :plane,
       :permissions_door,
       Path.expand("../apps/plane/test/support/fake-permissions", __DIR__)
