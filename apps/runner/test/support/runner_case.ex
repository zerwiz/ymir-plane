defmodule Plane.RunnerCase do
  @moduledoc "A throwaway home (Plane.HomeCase) and a way to let this seat's runner run what is placed on it."
  use ExUnit.CaseTemplate

  using do
    quote do
      use Plane.HomeCase
      import Plane.RunnerCase
    end
  end

  @doc "Let this seat's runner take and run everything placed on it, as its loop would, until nothing is left."
  def run_seat(seat \\ Plane.Work.default_seat(), depth \\ 0) do
    orders = Plane.Runner.Link.Local.claim(seat, 10)
    for o <- orders, do: Plane.Runner.Exec.run(o, Plane.Runner.Link.Local)
    if orders != [] and depth < 20, do: run_seat(seat, depth + 1), else: :ok
  end
end
