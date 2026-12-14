defmodule YmirCanary.Config do
  @moduledoc """
  Where every road is. Nothing names a machine: the values come from the environment, then from the
  home (state shelf and fleet registry). Tests replace every door with a stand-in.
  """

  defstruct [
    :root, :state, :machine, :seat_key, :project,
    :bridge_url, :doors_url, :honcho_url,
    :eindri_start, :reply, :engine, :notify, :gh, :git,
    :repo, :base, :kind, :gimle, :home, :home_sync, :home_door, :heart,
    :acclaim, :switch_dir,
    ssh: "ssh",
    heartbeat_stale_s: 60,
    interval_ms: 3_600_000,
    poll_ms: 5_000,
    probe_timeout_ms: 20_000,
    dispatch_timeout_ms: 300_000,
    work_timeout_ms: 600_000,
    report_timeout_ms: 300_000,
    wake_timeout_ms: 120_000,
    pr_timeout_ms: 300_000,
    brief_timeout_ms: 300_000,
    review_timeout_ms: 5_400_000,
    merge_timeout_ms: 1_200_000,
    deliver_every: 0,
    remember_alert: true
  ]

  @doc """
  The Ymir tree whose doors the canary drives: `YMIR_CANARY_ROOT` (Ymir's shim sets it to its own tree), else the
  pinned runtime. Since the canary moved into the plane (plan 259 §15.16) the tree it lives in is not Ymir.
  """
  def default_root, do: env("YMIR_CANARY_ROOT") || Path.join(System.user_home!(), "ymir-runtime")

  @doc "Read this seat's configuration. `over` wins over everything (used by tests)."
  def load(over \\ []) do
    root = over[:root] || default_root()
    state = over[:state] || env("YMIR_STATE_DIR") || state_shelf(root)
    machine = over[:machine] || env("YMIR_CANARY_MACHINE") || hostname()
    fleet = fleet(env("YMIR_FLEET_REGISTRY") || Path.expand("../hodd/data/fleet.json", state))
    heart = fleet["heart"]
    row = get_in(fleet, ["hosts", heart || ""]) || %{}
    here? = heart in [nil, machine]
    heart_host = if here?, do: "127.0.0.1", else: row["tailnet"]

    gimle =
      env("YMIR_CANARY_GIMLE") ||
        cond do
          here? -> Path.join(System.user_home!(), "gimle/desk/data")
          row["user"] && row["tailnet"] -> "ssh:#{row["user"]}@#{row["tailnet"]}:gimle/desk/data"
          true -> nil
        end

    project = env("YMIR_CANARY_PROJECT") || Path.join(System.user_home!(), "ymir")
    # the helm's own road: only the project clone's door knows its clone as Ymir and seats through the
    # engine. From the pin or a worktree the same clone reads "unregistered" and takes the old road.
    clone_door = Path.join(project, "bin/agents/eindri-start.sh")

    base = %__MODULE__{
      root: root,
      state: state,
      machine: machine,
      # a public repository never sees a host name: a seat is known there by a short digest
      seat_key: :crypto.hash(:sha256, machine) |> Base.encode16(case: :lower) |> binary_part(0, 8),
      project: project,
      bridge_url: env("YMIR_CANARY_BRIDGE_URL") || "http://127.0.0.1:4602/health",
      doors_url: env("YMIR_CANARY_DOORS_URL") || "http://127.0.0.1:8316/health",
      honcho_url: env("YMIR_CANARY_HONCHO_URL") || (heart_host && "http://#{heart_host}:8000/health"),
      eindri_start: if(File.exists?(clone_door), do: clone_door, else: Path.join(root, "bin/agents/eindri-start.sh")),
      reply: Path.join(root, "bin/agents/reply.sh"),
      engine: Path.join(root, "bin/engine/ymir-engine.sh"),
      notify: Path.join(root, "bin/notify/send.sh"),
      acclaim: Path.join(root, "bin/agents/eindri-acclaim.sh"),
      switch_dir: env("GIMLE_SWITCH_DIR"),
      gh: "gh",
      git: "git",
      repo: env("YMIR_CANARY_REPO") || "zerwiz/ymir",
      base: env("YMIR_CANARY_BASE") || "canary/base",
      kind: env("YMIR_CANARY_KIND") || "claude",
      gimle: gimle,
      home: Path.dirname(state),
      home_sync: Path.join(root, "bin/vault/home-sync.sh"),
      home_door: Path.join(root, "bin/vault/home-door.sh"),
      # where the judge sits, when that is another machine
      heart: if(!here? && row["user"] && row["tailnet"], do: "#{row["user"]}@#{row["tailnet"]}"),
      deliver_every: int(env("YMIR_CANARY_DELIVER_EVERY"), 0)
    }

    struct!(base, over)
  end

  defp env(name) do
    case System.get_env(name) do
      v when v in [nil, ""] -> nil
      v -> v
    end
  end

  defp int(nil, default), do: default

  defp int(text, default) do
    case Integer.parse(text) do
      {n, ""} when n >= 0 -> n
      _ -> default
    end
  end

  defp hostname do
    {:ok, name} = :inet.gethostname()
    name |> to_string() |> String.split(".") |> hd() |> String.downcase()
  end

  defp state_shelf(root) do
    script = ~s(. "$1" >/dev/null 2>&1 && hoard_state_dir _v >/dev/null 2>&1 && printf %s "$_v")

    case System.cmd("bash", ["-c", script, "_", Path.join(root, "bin/vault/hoard-lib.sh")]) do
      {out, 0} when out != "" -> out
      _ -> raise "the home resolver could not name the state shelf (bin/vault/hoard-lib.sh)"
    end
  end

  defp fleet(path) do
    with {:ok, text} <- File.read(path), {:ok, %{} = map} <- JSON.decode(text) do
      map
    else
      _ -> %{}
    end
  end
end
