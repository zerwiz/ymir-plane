defmodule Plane.HomeCase do
  @moduledoc "A throwaway home with rooms and writers, for tests. Nothing in it is anyone's."
  use ExUnit.CaseTemplate

  using do
    quote do
      use Plane.DataCase, async: false
      import Plane.HomeCase
      alias Plane.{Rooms, Scheduler, Threads}
      alias Plane.Rooms.Loader
      alias Plane.Threads.{Run, Thread}
    end
  end

  setup do
    home = Path.join(System.tmp_dir!(), "plane-home-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(home, "bilskirnir/rooms"))
    File.mkdir_p!(Path.join(home, "bilskirnir/writers"))
    File.mkdir_p!(Path.join(home, "hodd/identity"))
    File.mkdir_p!(Path.join(home, "hodd/data"))

    File.write!(Path.join(home, "hodd/identity/projects.yaml"), """
    projects:
      - id: example-project
        name: Example
        machine: seat-a
    """)

    File.write!(
      Path.join(home, "hodd/data/fleet.json"),
      ~s({"hosts": {"seat-a": {"roles": ["dev"], "state": "up"}, "seat-b": {"roles": ["heart"], "state": "up"}}})
    )

    Application.put_env(:ymir_plane, :home, home)

    on_exit(fn ->
      Application.delete_env(:ymir_plane, :home)
      File.rm_rf(home)
    end)

    {:ok, home: home}
  end

  def room!(home, id, yaml, files \\ %{}) do
    dir = Path.join([home, "bilskirnir/rooms", id])
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "room.yaml"), yaml)
    for {name, body} <- files, do: File.write!(Path.join(dir, name), body)
    dir
  end

  def writer!(home, id, yaml),
    do: File.write!(Path.join([home, "bilskirnir/writers", id <> ".yaml"]), yaml)

  def command_room(home, id, cron, command, extra \\ "") do
    room!(home, id, """
    id: #{id}
    title: Test room #{id}
    kind: command
    schedule: { cron: "#{cron}", timezone: Etc/UTC }
    command: #{command}
    #{extra}
    """)
  end

  def drain, do: Oban.drain_queue(queue: :runs, with_scheduled: true, with_recursion: true)

  @doc "Let this seat's runner take and run everything placed on it, as its loop would, until nothing is left."
  def run_seat(seat \\ Plane.Work.default_seat(), depth \\ 0) do
    orders = Plane.Runner.Link.Local.claim(seat, 10)
    for o <- orders, do: Plane.Runner.Exec.run(o, Plane.Runner.Link.Local)
    if orders != [] and depth < 20, do: run_seat(seat, depth + 1), else: :ok
  end

  def utc(s), do: DateTime.from_iso8601(s) |> elem(1) |> Plane.Schedule.usec()
end
