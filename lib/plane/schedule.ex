defmodule Plane.Schedule do
  @moduledoc """
  Cron in an IANA time zone (plan 259 §5.2). Times in and out are UTC; the cron is read in the room's zone, so
  `0 6 * * *` in a European zone stays at six o'clock local time across daylight saving.
  """

  alias Crontab.CronExpression.Parser

  @type t :: %{cron: Crontab.CronExpression.t(), timezone: String.t(), source: String.t()}

  @spec parse(String.t(), String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(cron, timezone \\ "Etc/UTC") when is_binary(cron) and is_binary(timezone) do
    with {:ok, expr} <- Parser.parse(cron),
         {:ok, _} <- DateTime.now(timezone, Tz.TimeZoneDatabase) do
      {:ok, %{cron: expr, timezone: timezone, source: cron}}
    else
      {:error, :time_zone_not_found} -> {:error, "unknown time zone #{inspect(timezone)}"}
      {:error, msg} when is_binary(msg) -> {:error, "bad cron #{inspect(cron)}: #{msg}"}
      {:error, other} -> {:error, "bad schedule: #{inspect(other)}"}
    end
  end

  @doc "The first slot strictly after `t0` (UTC)."
  @spec next_after(t(), DateTime.t()) :: DateTime.t()
  def next_after(%{cron: expr, timezone: tz}, %DateTime{} = t0) do
    local =
      t0
      |> DateTime.shift_zone!(tz, Tz.TimeZoneDatabase)
      |> DateTime.to_naive()
      |> NaiveDateTime.truncate(:second)
      |> Map.put(:second, 0)
      |> NaiveDateTime.add(60, :second)

    {:ok, naive} = Crontab.Scheduler.get_next_run_date(expr, local)
    to_utc(naive, tz)
  end

  @doc "Every slot in `(from, to]`, oldest first, at most `limit`."
  @spec slots_between(t(), DateTime.t(), DateTime.t(), pos_integer()) :: [DateTime.t()]
  def slots_between(schedule, from, to, limit \\ 1000) do
    Stream.unfold(from, fn t ->
      n = next_after(schedule, t)
      if DateTime.compare(n, to) == :gt, do: nil, else: {n, n}
    end)
    |> Enum.take(limit)
  end

  @doc "Microsecond precision, as every timestamp column holds it."
  def usec(%DateTime{} = t), do: %{t | microsecond: {elem(t.microsecond, 0), 6}}

  # A local time that does not exist (spring forward) runs at the first instant after the gap; a time that exists
  # twice (fall back) runs once, at its first occurrence.
  defp to_utc(naive, tz) do
    case DateTime.from_naive(naive, tz, Tz.TimeZoneDatabase) do
      {:ok, dt} -> DateTime.shift_zone!(dt, "Etc/UTC")
      {:ambiguous, first, _second} -> DateTime.shift_zone!(first, "Etc/UTC")
      {:gap, _before, just_after} -> DateTime.shift_zone!(just_after, "Etc/UTC")
    end
    |> usec()
  end
end
