defmodule Plane.LimitsTest do
  use ExUnit.Case, async: true
  alias Plane.Limits

  test "a provider's words say which kind of refusal it is" do
    assert Limits.kind("429 Too Many Requests") == :limit
    assert Limits.kind("usage limit reached for your plan") == :limit
    assert Limits.kind("529 Overloaded") == :overload
    assert Limits.kind("402 insufficient credit balance") == :credit
    assert Limits.kind("connection refused") == :down
  end

  test "the reset the words name, in seconds" do
    assert Limits.reset_in("try again in 2h 13m") == 7980
    assert Limits.reset_in("please retry after 45 seconds") == 45
    assert Limits.reset_in("Retry-After: 30") == 30
    now = ~U[2026-12-12 10:00:00Z]
    assert Limits.reset_in("resets at 2026-12-12T11:00:00Z", now) == 3600
    assert Limits.reset_in("rate limited") == nil
  end

  test "the plan: next lane first, then wait, then give up; credit is never scheduled" do
    j = fn _ -> 0 end
    assert Limits.plan(["a", "b"], 1, 0, :limit, 120, j) == {:next_lane, "b"}
    assert Limits.plan(["a", "b"], 2, 0, :limit, 120, j) == {:wait, 180, "a"}
    assert Limits.plan(["a"], 1, 0, :overload, nil, j) == {:wait, 10, "a"}
    assert Limits.plan(["a"], 3, 0, :overload, nil, j) == {:wait, 40, "a"}
    assert {:give_up, _} = Limits.plan(["a"], 6, 0, :limit, 120, j)
    assert {:give_up, "a credit" <> _} = Limits.plan(["a", "b"], 1, 0, :credit, nil, j)
    assert {:give_up, why} = Limits.plan(["a"], 1, 6 * 3600 - 10, :limit, 600, j)
    assert why =~ "six-hour"
  end
end
