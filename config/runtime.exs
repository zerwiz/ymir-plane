import Config

# Every value the running plane needs comes from its environment (the systemd unit's EnvironmentFile).
# Nothing here names a machine, a person or a path in anyone's home.
# A runner-only seat (PLANE_ROLE=runner) keeps no database: the plane on the heart holds the one record.
if config_env() == :prod and System.get_env("PLANE_ROLE") != "runner" do
  config :ymir_plane, Plane.Repo,
    url: System.get_env("PLANE_DATABASE_URL") || raise("PLANE_DATABASE_URL is not set"),
    pool_size: String.to_integer(System.get_env("PLANE_DB_POOL", "5"))
end

if config_env() != :test do
  config :ymir_plane, :http,
    enabled: true,
    # Loopback only: the halls listen on loopback, and a door nobody named is never opened.
    ip: System.get_env("PLANE_BIND", "127.0.0.1"),
    port: String.to_integer(System.get_env("PLANE_PORT", "3897"))
end
