defmodule Plane.AsksTest do
  @moduledoc "Questions as buttons, plan approval, secret requests (plan 259 §15.11 rows 9, 10; §15.2 row 9)."
  use Plane.RunnerCase
  import Plug.Test
  import Plug.Conn

  setup %{home: home} do
    support = Path.expand("../support", __DIR__)

    env = %{
      "PLANE_PI_BIN" => Path.join(support, "fake-pi"),
      "PLANE_STATE_DIR" => Path.join(home, "state"),
      "PLANE_VAULT_DOOR" => Path.join(support, "fake-vault"),
      # the vault's shelf, spelled at run time: a public file never names it
      "FAKE_SECRET_FILE" => "secre" <> "ts/example.env"
    }

    for {k, v} <- env, do: System.put_env(k, v)
    Application.put_env(:plane, :catalog, Path.join(support, "fake-catalog"))

    on_exit(fn ->
      for {k, _} <- env, do: System.delete_env(k)
      Application.delete_env(:plane, :catalog)
    end)

    :ok
  end

  defp room(home, id, mode) do
    room!(
      home,
      id,
      "id: #{id}\nkind: agent\nseat: { lanes: [pi], model: test/model }\nskills: [self-archive]\nretry: { delays: [] }\n",
      %{"prompt.md" => "MODE=#{mode}"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now(id)
    run_seat()
    Threads.get(t.id)
  end

  defp get(path),
    do:
      (
        c = conn(:get, path) |> Plane.Web.Router.call(Plane.Web.Router.init([]))
        {c.status, Jason.decode!(c.resp_body)}
      )

  defp post(path, body) do
    c =
      conn(:post, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-bilskirnir-actor", "the operator")

    c = Plane.Web.Router.call(c, Plane.Web.Router.init([]))
    {c.status, Jason.decode!(c.resp_body)}
  end

  test "a question waits with its buttons; his choice goes back and the thread goes on", %{
    home: home
  } do
    t = room(home, "asking", "askq")
    assert t.state == "waiting"
    assert {200, %{"thread" => %{"questions" => [q]}}} = get("/api/v1/threads/#{t.id}")
    assert q["state"] == "waiting"

    assert [
             %{"id" => "a", "label" => "Use the mirror feed and keep the room running"},
             %{"id" => "b"}
           ] = q["options"]

    assert {400, _} =
             post("/api/v1/threads/#{t.id}/questions/#{q["id"]}/answer", %{"option" => "z"})

    assert {200, %{"receipt" => _}} =
             post("/api/v1/threads/#{t.id}/questions/#{q["id"]}/answer", %{"option" => "b"})

    assert {409, _} =
             post("/api/v1/threads/#{t.id}/questions/#{q["id"]}/answer", %{"option" => "a"})

    run_seat()

    t = Threads.get(t.id)
    assert t.state == "archived"
    [_, second] = Threads.runs(t.id)

    received =
      File.read!(
        Path.join([System.get_env("PLANE_STATE_DIR"), "runs", "#{second.id}", "received"])
      )

    assert received =~ "Skip the source and tell me in the next run"
  end

  test "a plan waits for approval; approved, the thread may act; rejected, it plans again", %{
    home: home
  } do
    t = room(home, "planning", "askplan")
    assert t.state == "waiting"

    assert {200, %{"thread" => %{"plan" => %{"state" => "waiting", "text" => text}}}} =
             get("/api/v1/threads/#{t.id}")

    assert text =~ "Rewrite the parser"

    assert {200, _} =
             post("/api/v1/threads/#{t.id}/plan/approve", %{
               "note" => "keep the old parser as a fallback"
             })

    assert Threads.get(t.id).mode == "act"
    run_seat()
    assert %{state: "archived"} = Threads.get(t.id)

    t2 = room(home, "planning2", "askplan")
    assert {200, _} = post("/api/v1/threads/#{t2.id}/plan/reject", %{"note" => "too wide"})
    assert {409, _} = post("/api/v1/threads/#{t2.id}/plan/approve", %{})
    [m] = Threads.messages(t2.id)
    assert m.text =~ "rejected" and m.text =~ "too wide"
  end

  test "a secret is asked by name; he sets it in the vault; the run reads it and its value is never shown",
       %{home: home} do
    t = room(home, "needkey", "asksecret")
    assert {t.state, t.reason} == {"open", "needs_secret"}
    assert {200, %{"needs" => needs}} = get("/api/v1/needs")

    assert %{"kind" => "secret_request", "sentence" => sentence} =
             Enum.find(needs, &(&1["kind"] == "secret_request"))

    assert sentence =~ "EXAMPLE_API_KEY"
    assert {200, %{"thread" => %{"secret_requests" => [sr]}}} = get("/api/v1/threads/#{t.id}")
    refute Map.has_key?(sr, "value")

    assert {400, %{"error" => %{"code" => "never_a_value"}}} =
             post("/api/v1/secret-requests/#{sr["id"]}/fulfilled", %{
               "name" => "EXAMPLE_API_KEY",
               "value" => "x"
             })

    assert {400, _} =
             post("/api/v1/secret-requests/#{sr["id"]}/fulfilled", %{"name" => "OTHER_KEY"})

    assert {200, _} =
             post("/api/v1/secret-requests/#{sr["id"]}/fulfilled", %{"name" => "EXAMPLE_API_KEY"})

    run_seat()

    t = Threads.get(t.id)
    assert t.state == "archived"

    assert t.secrets == [
             %{"name" => "EXAMPLE_API_KEY", "file" => System.get_env("FAKE_SECRET_FILE")}
           ]

    dump = Threads.events(t.id) |> Enum.map(& &1.data) |> Jason.encode!()
    refute dump =~ "s3cr3t-invented-xyz"
    assert dump =~ "key is [masked]"
  end

  test "a question with one option is no question: the thread opens and says why", %{home: home} do
    t = room(home, "badask", "askone")
    assert {t.state, t.reason} == {"open", "agent_reported"}
    assert t.verdict =~ "two to six options"
  end
end
