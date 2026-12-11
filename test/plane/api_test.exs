defmodule Plane.ApiTest do
  use Plane.HomeCase
  import Plug.Test
  import Plug.Conn

  defp call(method, path, body \\ nil, headers \\ []) do
    conn = conn(method, path, body && Jason.encode!(body))
    conn = if body, do: put_req_header(conn, "content-type", "application/json"), else: conn
    conn = Enum.reduce(headers, conn, fn {k, v}, c -> put_req_header(c, k, v) end)
    c = Plane.Web.Router.call(conn, Plane.Web.Router.init([]))
    {c.status, Jason.decode!(c.resp_body)}
  end

  test "rooms and threads read and steer over the API", %{home: home} do
    command_room(home, "api", "0 * * * *", ~s(["true"]))
    Loader.load_all()

    assert {200, %{"rooms" => [%{"id" => "api", "paused" => false}]}} = call(:get, "/rooms")

    assert {201, %{"thread" => %{"id" => tid, "state" => "queued"}}} =
             call(:post, "/rooms/api/run")

    assert {409, _} = call(:post, "/rooms/api/run")
    drain()

    assert {200, %{"thread" => %{"state" => "archived"}, "runs" => [_], "events" => events}} =
             call(:get, "/threads/#{tid}")

    assert Enum.any?(events, &(&1["type"] == "verdict"))
    assert {200, %{"threads" => [_]}} = call(:get, "/threads?room=api&state=archived")

    assert {200, %{"room" => %{"paused" => true}}} =
             call(:post, "/rooms/api/pause", %{"reason" => "testing"})

    assert {200, %{"room" => %{"paused" => false}}} = call(:post, "/rooms/api/resume")
    assert {404, _} = call(:get, "/rooms/nope")
  end

  test "writes need the token when one is set, and a browser page's origin is refused", %{
    home: home
  } do
    command_room(home, "w", "0 * * * *", ~s(["true"]))
    Loader.load_all()
    token = "test-" <> "token-value"
    System.put_env("PLANE_API_TOKEN", token)
    bearer = "Bear" <> "er " <> token
    on_exit(fn -> System.delete_env("PLANE_API_TOKEN") end)

    assert {401, _} = call(:post, "/rooms/w/pause")

    assert {200, _} =
             call(:post, "/rooms/w/pause", %{}, [{"authorization", bearer}])

    assert {403, _} =
             call(:post, "/rooms/w/resume", %{}, [
               {"authorization", bearer},
               {"origin", "https://example.org"}
             ])

    assert {200, _} = call(:get, "/rooms")
  end
end
