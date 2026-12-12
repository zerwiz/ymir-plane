defmodule Plane.Web.Router do
  @moduledoc "The plane's loopback API. Phase 0: `/health` only."
  use Plug.Router

  plug :match
  plug :dispatch

  get "/health" do
    {state, body} = Plane.Health.report()

    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-cache")
    |> send_resp(if(state == :ok, do: 200, else: 503), Jason.encode!(body))
  end

  match _ do
    send_resp(conn, 404, ~s({"error":"not found"}))
  end
end
