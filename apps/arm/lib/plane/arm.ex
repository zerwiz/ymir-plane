defmodule Plane.Arm do
  @moduledoc """
  Plan 392 step 1: the arm kept seated by the plane. The arm is the primary agent of the heart: a pi pane in herdr's
  `arm` workspace, holding the seat lock and the Telegram channel. Ymir already knows how to seat it, and the plane
  does not do it a second way: it drives Ymir's own door, `bin/seat/arm-seat.sh`:

    * `status` — what stands (a TOON row: heart, pane, pi_pid, lock_owner, channel_holder, whole); exit 0 when whole
    * `ensure` — one pass: seat pi in herdr, give it the lock, connect the channel. It never starts a second pi,
      takes a channel or a lock from a live holder, or kills anything.

  `PLANE_ARM` chooses: `off` (the default), `watch` (status and alerts only), `supervise` (and `ensure`). Until the
  plane's keeper has proved itself, Ymir's own `ymir-arm` unit keeps running (plan 392 §3); `ensure` is safe beside it.
  """

  def mode do
    case Application.get_env(:plane, :arm_mode) || System.get_env("PLANE_ARM") || "off" do
      m when m in ["watch", :watch] -> :watch
      m when m in ["supervise", :supervise] -> :supervise
      _ -> :off
    end
  end

  def every_ms, do: String.to_integer(System.get_env("PLANE_ARM_EVERY_S", "60")) * 1000

  def door,
    do:
      Application.get_env(:plane, :arm_door) || System.get_env("PLANE_ARM_DOOR") ||
        Path.join(Plane.Ymir.runtime(), "bin/seat/arm-seat.sh")

  def notify_door,
    do:
      Application.get_env(:plane, :notify_door) || System.get_env("PLANE_NOTIFY_DOOR") ||
        Path.join(Plane.Ymir.runtime(), "bin/notify/send.sh")

  @doc "Ask the door what stands. `{:ok, %{heart:, whole:, ...}}`, or `{:unknown, why}` when it cannot be read."
  def status do
    case run([door(), "status"]) do
      {out, code} when code in [0, 1] ->
        case parse(out) do
          %{} = row -> {:ok, row}
          nil -> {:unknown, "the arm door answered no row: " <> String.slice(out, 0, 200)}
        end

      {out, code} ->
        {:unknown, "the arm door exited #{code}: " <> String.slice(String.trim(out), 0, 200)}
    end
  end

  @doc "One seating pass. Answers the door's own words."
  def ensure do
    {out, code} = run([door(), "ensure"])
    {code, String.slice(String.trim(out), -400, 400)}
  end

  @doc "The status row, read from the door's TOON."
  def parse(out) do
    lines = String.split(out, "\n", trim: true)

    with [head | rows] <- Enum.drop_while(lines, &(not String.starts_with?(&1, "arm["))),
         [_, fields] <- Regex.run(~r/\{([^}]*)\}/, head),
         [row | _] <- rows do
      keys = String.split(fields, ",")
      vals = Regex.scan(~r/"([^"]*)"/, row) |> Enum.map(&List.last/1)

      if length(vals) == length(keys),
        do: Map.new(Enum.zip(Enum.map(keys, &String.to_atom/1), vals)),
        else: nil
    else
      _ -> nil
    end
  end

  @doc "Say it once, through the house's hotline. `PLANE_ARM_ALERT=dry` passes `--dry-run`."
  def alert(severity, key, message) do
    args =
      ["--source", "engine", "--severity", severity, "--key", key, "--message", message] ++
        if(System.get_env("PLANE_ARM_ALERT") == "dry", do: ["--dry-run"], else: [])

    run([notify_door() | args])
  end

  defp run([script | args]) do
    System.cmd("bash", [script | args],
      stderr_to_stdout: true,
      env:
        [{"YMIR_ARM_NAP", System.get_env("YMIR_ARM_NAP") || ""}]
        |> Enum.reject(&(elem(&1, 1) == ""))
    )
  rescue
    e -> {Exception.message(e), 127}
  end
end
