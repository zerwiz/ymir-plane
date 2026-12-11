import Config

config :ymir_plane, Plane.Repo,
  url: System.get_env("PLANE_DATABASE_URL", "ecto://ymir_plane@localhost/ymir_plane_dev"),
  pool_size: 5
