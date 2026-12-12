defmodule Plane.Role do
  @moduledoc """
  What this BEAM is (plan 259 §15.12). `PLANE_ROLE`: `plane` (the record only), `runner` (this seat's runner only,
  talking to `PLANE_URL` over the tailnet), or `both` (the default: a plane with its own seat's runner).
  """

  def role do
    case Application.get_env(:plane, :role) || System.get_env("PLANE_ROLE") || "both" do
      r when r in ["plane", :plane] -> :plane
      r when r in ["runner", :runner] -> :runner
      _ -> :both
    end
  end

  def plane?, do: role() in [:plane, :both]

  def runner?,
    do: role() in [:runner, :both] and Application.get_env(:plane, :runner_enabled, true)

  def seat, do: System.get_env("PLANE_SEAT") || Plane.Seats.self_name()
  def executor, do: "runner:" <> seat()

  @doc "The boot sweep and the loops are off in tests, which drive them by hand."
  def worker?(key), do: Keyword.get(Application.get_env(:plane, :workers, []), key, true)
end
