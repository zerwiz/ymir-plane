defmodule Plane.Web.Router do
  @moduledoc """
  The plane's HTTP door: `/health`, and the API at `/api/v1` (`Plane.Web.V1`).

      GET  /health                        {"ok": true, ...}
      *    /api/v1/...                    Plane.Web.V1
  """
  use Plug.Router

  plug :match
  plug :dispatch

  get "/health" do
    {state, body} = Plane.Health.report()
    json(conn, if(state == :ok, do: 200, else: 503), body)
  end

  forward "/api/v1", to: Plane.Web.V1

  match _ do
    json(conn, 404, %{error: "not found"})
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-cache")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end
end
