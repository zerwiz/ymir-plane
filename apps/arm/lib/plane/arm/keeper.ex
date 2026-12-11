defmodule Plane.Arm.Keeper do
  @moduledoc """
  The plane's arm keeper (plan 392 step 1). Every `PLANE_ARM_EVERY_S` seconds it asks the arm door what stands:

    * not this seat's arm (`heart: no`) — nothing to do, said once in the log;
    * whole — nothing to do; if a loss was open, the return is written on its thread and said once;
    * not whole — in `supervise` it runs `ensure` and asks again. Seated again: an **archived** thread names what was
      lost and that it was seated (a killed arm is noticed and named). Still lost on a second check: an **open**
      thread with its reason, and **one** alert. Never a second alert for the same loss.
  """
  use GenServer
  require Logger
  alias Plane.Arm

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    send(self(), :tick)
    {:ok, initial()}
  end

  def initial, do: %{fails: 0, open: nil, said_not_heart: false}

  @impl true
  def handle_info(:tick, s) do
    s =
      try do
        tick(s, Arm.mode())
      rescue
        e ->
          Logger.error("plane arm: the check failed: #{Exception.message(e)}")
          s
      end

    Process.send_after(self(), :tick, Arm.every_ms())
    {:noreply, s}
  end

  @doc "One check. Pure apart from the doors and the record; tests call it directly."
  def tick(s, :off), do: s

  def tick(s, mode) do
    case Arm.status() do
      {:ok, %{heart: "no"}} ->
        unless s.said_not_heart,
          do: Logger.info("plane arm: this seat is not the heart; the arm is not kept here")

        %{s | said_not_heart: true}

      {:ok, %{whole: "yes"}} ->
        back(s)

      {:ok, row} ->
        lost(s, mode, describe(row))

      {:unknown, why} ->
        lost(s, mode, why)
    end
  end

  defp lost(s, :supervise, what) do
    {code, said} = Arm.ensure()

    case Arm.status() do
      {:ok, %{whole: "yes"}} ->
        Plane.Threads.record_system(%{
          trigger: "arm",
          title: "The arm on #{Plane.Role.seat()}",
          state: "archived",
          verdict: "The arm was lost (#{what}) and seated again by the plane.",
          events: [
            {"arm.lost", %{"summary" => "the arm was lost: " <> what}},
            {"arm.seated", %{"summary" => "seated again (ensure exit #{code})", "door" => said}}
          ]
        })

        back(%{s | fails: 0})

      _ ->
        still_lost(s, what <> "; ensure exit #{code}: " <> said)
    end
  end

  defp lost(s, :watch, what), do: still_lost(s, what)

  defp still_lost(s, what) do
    s = %{s | fails: s.fails + 1}

    cond do
      s.open != nil ->
        s

      s.fails < 2 ->
        s

      true ->
        {:ok, t} =
          Plane.Threads.record_system(%{
            trigger: "arm",
            title: "The arm on #{Plane.Role.seat()}",
            state: "open",
            reason: "crash",
            verdict:
              "The arm is lost: #{what}.\nRun bin/seat/arm-seat.sh status on the heart; if it stays lost, seat it by hand with bin/seat/arm-seat.sh ensure.",
            events: [
              {"arm.lost", %{"summary" => "the arm is lost: " <> String.slice(what, 0, 200)}}
            ]
          })

        Arm.alert(
          "HIGH",
          "plane-arm-" <> Plane.Role.seat(),
          "The arm on #{Plane.Role.seat()} is lost: #{String.slice(what, 0, 160)} (thread #{t.id})"
        )

        %{s | open: t.id}
    end
  end

  defp back(%{open: nil} = s), do: %{s | fails: 0}

  defp back(s) do
    Plane.Threads.event(s.open, nil, "arm.back", %{
      "summary" => "the arm is whole again; dismiss this when read"
    })

    Arm.alert(
      "INFO",
      "plane-arm-" <> Plane.Role.seat(),
      "The arm on #{Plane.Role.seat()} is whole again (thread #{s.open})."
    )

    %{s | open: nil, fails: 0}
  end

  defp describe(row) do
    "pane #{row[:pane]}, pi #{row[:pi_pid]}, lock #{row[:lock_owner]}, channel #{row[:channel_holder]}"
  end
end
