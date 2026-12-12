defmodule Plane.WindowTest do
  @moduledoc "The thread window's routes (plan 259 §15.10, §15.11, §15.14): files, terminal, commands, fork, move, steer, attachments."
  use Plane.RunnerCase
  import Plug.Test
  import Plug.Conn
  alias Plane.Runner.{Exec, Loop}
  alias Plane.Runner.Link.Local

  setup %{home: home} do
    support = Path.expand("../support", __DIR__)
    runtime = Path.join(home, "runtime")
    File.mkdir_p!(Path.join(runtime, ".agents/skills/review-pr"))

    File.write!(
      Path.join(runtime, ".agents/skills/review-pr/SKILL.md"),
      "---\nname: review-pr\ndescription: Review a pull request against the rules\n---\n"
    )

    env = %{
      "PLANE_PI_BIN" => Path.join(support, "fake-pi"),
      "PLANE_STATE_DIR" => Path.join(home, "state"),
      "PLANE_YMIR_RUNTIME" => runtime
    }

    for {k, v} <- env, do: System.put_env(k, v)
    Application.put_env(:plane, :catalog, Path.join(support, "fake-catalog"))

    on_exit(fn ->
      for {k, _} <- env, do: System.delete_env(k)
      Application.delete_env(:plane, :catalog)
    end)

    :ok
  end

  defp get(path) do
    c = conn(:get, path) |> Plane.Web.Router.call(Plane.Web.Router.init([]))
    {c.status, Jason.decode!(c.resp_body)}
  end

  defp post(path, body) do
    c =
      conn(:post, path, Jason.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> Plane.Web.Router.call(Plane.Web.Router.init([]))

    {c.status, Jason.decode!(c.resp_body)}
  end

  defp thread_with_worktree(home) do
    wt = Path.join(home, "wt")
    File.mkdir_p!(Path.join(wt, "src"))
    File.write!(Path.join(wt, "src/a.ex"), "defmodule A do\nend\n")
    File.write!(Path.join(wt, "pic.png"), <<137, 80, 78, 71, 0, 0, 0, 1, 2, 3>>)
    {:ok, t} = Threads.create_chat(%{text: "hello", model: "test/model"})
    Repo.update_all(from(x in Thread, where: x.id == ^t.id), set: [worktree: wt])
    t
  end

  test "files and file read the thread's worktree on this seat; a path that leaves it is refused",
       %{home: home} do
    t = thread_with_worktree(home)

    assert {200, %{"root" => "wt", "entries" => entries}} =
             get("/api/v1/threads/#{t.id}/files?path=")

    assert %{"name" => "src", "type" => "dir"} in entries

    assert {200, %{"text" => "defmodule A do\nend\n", "binary" => false, "truncated" => false}} =
             get("/api/v1/threads/#{t.id}/file?path=src/a.ex")

    assert {200, %{"binary" => true, "mime" => "image/png", "base64" => _}} =
             get("/api/v1/threads/#{t.id}/file?path=pic.png")

    assert {400, _} = get("/api/v1/threads/#{t.id}/file?path=../../etc/passwd")
    assert {404, _} = get("/api/v1/threads/#{t.id}/file?path=nope.txt")
  end

  test "a thread on another seat says where its files are", %{home: home} do
    t = thread_with_worktree(home)
    Repo.update_all(from(x in Thread, where: x.id == ^t.id), set: [seat: "seat-b"])

    assert {503, %{"error" => %{"code" => "elsewhere", "message" => m}}} =
             get("/api/v1/threads/#{t.id}/files?path=")

    assert m =~ "seat-b"
  end

  test "the terminal answers honestly: no herdr pane, and the last output" do
    {:ok, t} = Threads.create_chat(%{text: "MODE=done", model: "test/model"})
    run_seat()

    assert {200, %{"available" => false, "why" => why, "tail" => tail}} =
             get("/api/v1/threads/#{t.id}/terminal")

    assert why =~ "not in a herdr pane"
    assert tail =~ "console-news-ok"
  end

  test "commands: the verbs this thread allows now, and the house's skills from the shelf" do
    {:ok, t} = Threads.create_chat(%{text: "MODE=fail", model: "test/model", parent_id: nil})
    run_seat()
    assert {200, %{"commands" => cmds}} = get("/api/v1/threads/#{t.id}/commands")
    names = Enum.map(cmds, & &1["name"])
    assert "review-pr" in names
    assert Enum.find(cmds, &(&1["name"] == "review-pr"))["about"] =~ "Review a pull request"
    assert Enum.all?(cmds, &(&1["kind"] in ["verb", "skill"]))
  end

  test "fork starts a new thread holding the conversation so far" do
    {:ok, t} = Threads.create_chat(%{text: "Remember the word juniper", model: "test/model"})
    run_seat()
    assert {200, %{"thread_id" => fid}} = post("/api/v1/threads/#{t.id}/fork", %{})
    [m] = Threads.messages(fid)

    assert m.text =~ "fork of thread @#{t.id}" and m.text =~ "Remember the word juniper" and
             m.text =~ "I am finished."

    assert Threads.get(fid).seat == t.seat
  end

  test "move: to another seat or project; a running thread is not moved" do
    {:ok, t} = Threads.create_chat(%{text: "hi", model: "test/model"})
    assert {200, _} = post("/api/v1/threads/#{t.id}/move", %{"to" => "seat", "value" => "seat-a"})
    assert Threads.get(t.id).seat == "seat-a"

    assert {400, %{"error" => %{"message" => m}}} =
             post("/api/v1/threads/#{t.id}/move", %{"to" => "seat", "value" => "nowhere"})

    assert m =~ "not in the fleet registry"

    assert {200, _} =
             post("/api/v1/threads/#{t.id}/move", %{
               "to" => "project",
               "value" => "example-project"
             })

    Repo.update_all(from(x in Thread, where: x.id == ^t.id), set: [state: "running"])
    assert {409, _} = post("/api/v1/threads/#{t.id}/move", %{"to" => "seat", "value" => "seat-b"})
  end

  test "steer reaches the running turn now, through the runner's heartbeat" do
    {:ok, t} = Threads.create_chat(%{text: "MODE=steer", model: "test/model"})
    [order] = Local.claim(Plane.Work.default_seat(), 1)
    run_id = order["run"]["id"]
    task = Task.async(fn -> Exec.run(order, Local) end)
    Process.sleep(300)

    assert {200, %{"message_id" => mid}} =
             post("/api/v1/threads/#{t.id}/messages", %{
               "text" => "look here instead",
               "mode" => "steer"
             })

    Loop.deliver_stops(Plane.Work.heartbeat([run_id]))
    Task.await(task, 10_000)

    steered =
      File.read!(Path.join([System.get_env("PLANE_STATE_DIR"), "runs", "#{run_id}", "steered"]))

    assert Jason.decode!(steered) == %{"type" => "steer", "message" => "look here instead"}
    assert Repo.get(Plane.Threads.Message, mid).state == "sent"
  end

  test "attachments are kept with the message, shown in Files, and handed to the run" do
    {:ok, t} = Threads.create_chat(%{text: "first", model: "test/model"})
    run_seat()
    png = Base.encode64(<<137, 80, 78, 71, 1, 2>>)

    assert {200, _} =
             post("/api/v1/threads/#{t.id}/messages", %{
               "text" => "look at this",
               "attachments" => [%{"name" => "shot.png", "mime" => "image/png", "base64" => png}]
             })

    assert {400, %{"error" => %{"message" => m}}} =
             post("/api/v1/threads/#{t.id}/messages", %{
               "text" => "too big",
               "attachments" => [
                 %{
                   "name" => "big.bin",
                   "base64" => Base.encode64(:binary.copy("x", 6 * 1024 * 1024))
                 }
               ]
             })

    assert m =~ "5 MB"

    [order] = Local.claim(Plane.Work.default_seat(), 1)
    Exec.run(order, Local)
    run_dir = Path.join([System.get_env("PLANE_STATE_DIR"), "runs", "#{order["run"]["id"]}"])
    assert File.read!(Path.join(run_dir, "attachments/shot.png")) == <<137, 80, 78, 71, 1, 2>>
    assert File.read!(Path.join(run_dir, "received")) =~ "Attached files"
    assert {200, %{"entries" => entries}} = get("/api/v1/threads/#{t.id}/files?path=attachments")
    assert [%{"name" => "shot.png"}] = entries
  end
end
