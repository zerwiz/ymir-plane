defmodule Plane.Limits do
  @moduledoc """
  What a provider's refusal means for the run (plan 259 §15.4 C28): a **limit** (rate or plan window) waits until the
  reset it names; an **overload** backs off, from 10 s; a **credit** limit is never scheduled (money is his).
  Read from the provider's own words; nothing is guessed when the words say nothing.
  """

  @doc "`:limit | :overload | :credit | :down` for a provider error's text."
  def kind(text) when is_binary(text) do
    cond do
      Regex.match?(
        ~r/(?i)insufficient.?(credit|funds|balance)|credit balance|payment required|\b402\b|billing/,
        text
      ) ->
        :credit

      Regex.match?(~r/(?i)\b529\b|overloaded|\b503\b|server is busy|capacity/, text) ->
        :overload

      Regex.match?(
        ~r/(?i)\b429\b|rate.?limit|usage limit|quota|too many requests|limit reached|plan limit/,
        text
      ) ->
        :limit

      true ->
        :down
    end
  end

  def kind(_), do: :down

  @doc "Seconds until the reset the text names, or nil. `now` is for tests."
  def reset_in(text, now \\ DateTime.utc_now())

  def reset_in(text, now) when is_binary(text) do
    unit = %{
      "s" => 1,
      "sec" => 1,
      "secs" => 1,
      "second" => 1,
      "seconds" => 1,
      "m" => 60,
      "min" => 60,
      "mins" => 60,
      "minute" => 60,
      "minutes" => 60,
      "h" => 3600,
      "hr" => 3600,
      "hour" => 3600,
      "hours" => 3600
    }

    cond do
      m =
          Regex.run(
            ~r/(?i)(?:in|after)\s+((?:\d+\s*(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)\b\s*)+)/,
            text
          ) ->
        Regex.scan(
          ~r/(?i)(\d+)\s*(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)\b/,
          Enum.at(m, 1)
        )
        |> Enum.map(fn [_, n, u] ->
          String.to_integer(n) * Map.get(unit, String.downcase(u), 1)
        end)
        |> Enum.sum()

      m = Regex.run(~r/(?i)retry-after:?\s*(\d+)/, text) ->
        String.to_integer(Enum.at(m, 1))

      m = Regex.run(~r/(\d{4}-\d\d-\d\dT\d\d:\d\d(?::\d\d(?:\.\d+)?)?(?:Z|[+-]\d\d:?\d\d))/, text) ->
        case DateTime.from_iso8601(Enum.at(m, 1)) do
          {:ok, t, _} -> max(DateTime.diff(t, now), 0)
          _ -> nil
        end

      true ->
        nil
    end
  end

  def reset_in(_, _), do: nil

  @rounds 5
  @max_wait_s 6 * 3600
  @buffer_s 60

  @doc """
  The plan for the next run after a limit: `{:next_lane, lane}` (move on at once), `{:wait, seconds, lane}` (every
  lane is at its limit: wait, then start the lanes again), or `{:give_up, why}`.

  `streak` is how many runs in a row ended at a limit (this one included); `waited_s` what the thread has already
  waited; `kind` and `reset_s` come from this run's provider.
  """
  def plan(lanes, streak, waited_s, kind, reset_s, round_jitter \\ &:rand.uniform/1) do
    lanes = if lanes in [nil, []], do: ["pi"], else: lanes
    n = length(lanes)

    cond do
      kind == :credit ->
        {:give_up, "a credit limit is never scheduled: it is his to settle"}

      rem(streak, n) != 0 ->
        {:next_lane, Enum.at(lanes, rem(streak, n))}

      div(streak, n) > @rounds ->
        {:give_up, "every lane was at its limit for #{@rounds} rounds"}

      true ->
        round = div(streak, n)

        wait =
          case {kind, reset_s} do
            {_, s} when is_integer(s) and s > 0 -> s + @buffer_s + round_jitter.(30)
            {:overload, _} -> min(10 * Integer.pow(2, round - 1), 600) + round_jitter.(5)
            _ -> min(60 * Integer.pow(2, round - 1), 3600) + round_jitter.(30)
          end

        if waited_s + wait > @max_wait_s,
          do:
            {:give_up,
             "waiting #{div(waited_s + wait, 60)} minutes for limits would pass the six-hour bound"},
          else: {:wait, wait, hd(lanes)}
    end
  end
end
