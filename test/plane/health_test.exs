defmodule Plane.HealthTest do
  use Plane.DataCase, async: false
  import Plug.Test

  test "/health answers 200 with the database up" do
    conn = conn(:get, "/health") |> Plane.Web.Router.call([])
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["status"] == "ok"
    assert body["database"] == "ok"
    assert body["service"] == "ymir-plane"
    assert is_integer(body["uptime_s"])
  end

  test "an unknown path is a 404, not a crash" do
    conn = conn(:get, "/nope") |> Plane.Web.Router.call([])
    assert conn.status == 404
  end
end
