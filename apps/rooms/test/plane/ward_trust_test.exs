defmodule Plane.WardTrustTest do
  @moduledoc "A runner through the record doors' ward (plan 259 §15.12): the ward names the seat; a seat claims and reports only its own."
  use Plane.HomeCase
  import Plug.Test
  import Plug.Conn

  setup do
    System.put_env("PLANE_API_TOKEN", "the-" <> "api-token-value")

    on_exit(fn ->
      System.delete_env("PLANE_API_TOKEN")
      System.delete_env("PLANE_TRUST_DOOR_WARD")
    end)

    :ok
  end

  defp post(path, body, seat \\ nil, ip \\ {127, 0, 0, 1}) do
    c =
      conn(:post, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> Map.put(:remote_ip, ip)

    c = if seat, do: put_req_header(c, "x-ymir-seat", seat), else: c
    c = Plane.Web.Router.call(c, Plane.Web.Router.init([]))
    {c.status, Jason.decode!(c.resp_body)}
  end

  test "trusted, the ward's seat claims its own work and nothing else" do
    System.put_env("PLANE_TRUST_DOOR_WARD", "1")
    {:ok, t} = Threads.create_chat(%{text: "hello", seat: "seat-a"})

    assert {403, %{"error" => %{"message" => m}}} =
             post("/api/v1/runner/claim", %{"seat" => "seat-b", "n" => 1}, "seat-a")

    assert m =~ "only its own work"

    assert {200, %{"orders" => [order]}} =
             post(
               "/api/v1/runner/claim",
               %{"seat" => "seat-a", "n" => 1, "executor" => "runner:seat-a"},
               "seat-a"
             )

    assert order["thread"]["id"] == t.id
    run_id = order["run"]["id"]

    assert {403, _} = post("/api/v1/runner/heartbeat", %{"run_ids" => [run_id]}, "seat-b")

    assert {403, _} =
             post(
               "/api/v1/runner/report",
               %{"op" => "finish", "run_id" => run_id, "result" => %{"verdict" => "proven"}},
               "seat-b"
             )

    assert {200, %{"stops" => []}} =
             post("/api/v1/runner/heartbeat", %{"run_ids" => [run_id]}, "seat-a")

    assert {200, _} =
             post(
               "/api/v1/runner/report",
               %{
                 "op" => "event",
                 "thread_id" => t.id,
                 "run_id" => run_id,
                 "type" => "agent.message",
                 "data" => %{"summary" => "hi"},
                 "request_id" => "w1"
               },
               "seat-a"
             )
  end

  test "untrusted, or not from loopback, the header names nobody: the token rules hold" do
    {:ok, _} = Threads.create_chat(%{text: "hello", seat: "seat-a"})
    assert {401, _} = post("/api/v1/runner/claim", %{"seat" => "seat-a"}, "seat-a")
    System.put_env("PLANE_TRUST_DOOR_WARD", "1")

    assert {401, _} =
             post("/api/v1/runner/claim", %{"seat" => "seat-a"}, "seat-a", {100, 64, 1, 2})

    assert {401, _} = post("/api/v1/runner/claim", %{"seat" => "seat-a"}, "Bad Seat!")
  end
end
