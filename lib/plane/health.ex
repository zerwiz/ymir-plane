defmodule Plane.Health do
  @moduledoc """
  What `/health` says: is the plane up, does its database answer, and how old it is. The canary on another machine
  reads this (plan 392 rule 5); it must stay cheap and never touch a harness.
  """

  @spec report() :: {:ok | :degraded, map()}
  def report do
    db = database()
    started = Plane.Clock.started_at()

    body = %{
      ok: db == "ok",
      service: "ymir-plane",
      version: to_string(Application.spec(:ymir_plane, :vsn)),
      status: if(db == "ok", do: "ok", else: "degraded"),
      database: db,
      started_at: started && DateTime.to_iso8601(started),
      uptime_s: started && DateTime.diff(DateTime.utc_now(), started)
    }

    {if(db == "ok", do: :ok, else: :degraded), Map.merge(body, extra())}
  end

  defp database do
    case Ecto.Adapters.SQL.query(Plane.Repo, "select 1", [], timeout: 2_000) do
      {:ok, _} -> "ok"
      {:error, e} -> "down: " <> Exception.message(e)
    end
  rescue
    e -> "down: " <> Exception.message(e)
  catch
    :exit, _ -> "down: no connection"
  end

  # Later phases add their own lines (the newest thread's age, rooms paused) through this hook.
  defp extra, do: Application.get_env(:ymir_plane, :health_extra, fn -> %{} end).()
end
