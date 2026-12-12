defmodule Plane.PermissionsWallsTest do
  @moduledoc "The permission is the walls (plan 394): read-only mounts the workspace read-only; secret paths are hidden."
  use Plane.RunnerCase

  @moduletag :bwrap

  setup %{home: home} do
    if System.find_executable("bwrap") == nil, do: flunk("bwrap is not installed")
    support = Path.expand("../support", __DIR__)
    perm = Path.join(home, "permissions.json")
    work = Path.join(home, "work")
    File.mkdir_p!(work)
    File.write!(Path.join(work, ".env"), "TOKEN=invented\n")

    env = %{
      "PLANE_PI_BIN" => Path.join(support, "fake-pi"),
      "PLANE_STATE_DIR" => Path.join(home, "state"),
      "FAKE_PERMISSIONS" => perm,
      "PLANE_SANDBOX_RO" =>
        Path.expand("../..", __DIR__) <> ":" <> Path.join(System.user_home!(), ".local")
    }

    for {k, v} <- env, do: System.put_env(k, v)
    Application.put_env(:plane, :catalog, Path.join(support, "fake-catalog"))
    Application.put_env(:plane, :sandbox, :bwrap)
    Plane.Permissions.forget()

    on_exit(fn ->
      for {k, _} <- env, do: System.delete_env(k)
      Application.delete_env(:plane, :catalog)
      Application.put_env(:plane, :sandbox, :none)
      Plane.Permissions.forget()
    end)

    {:ok, perm: perm, work: work}
  end

  defp run(home, id, work) do
    room!(
      home,
      id,
      "id: #{id}\nkind: agent\nproject: example-project\nworkdir: #{work}\nseat: { lanes: [pi], model: test/model }\nretry: { delays: [] }\n",
      %{"prompt.md" => "MODE=tryall"}
    )

    Loader.load_all()
    {:ok, t} = Threads.run_now(id)
    run_seat()
    Threads.get(t.id)
  end

  test "read-only: the workspace cannot be written, whatever the agent tries", %{
    home: home,
    perm: perm,
    work: work
  } do
    File.write!(
      perm,
      ~s({"default": "full", "projects": {"example-project": {"mode": "read-only"}}})
    )

    t = run(home, "ro", work)
    assert t.verdict =~ "work-readonly"
    refute File.exists?(Path.join(work, "written"))

    assert Enum.any?(
             Threads.events(t.id),
             &(&1.type == "permission" and &1.data["mode"] == "read-only")
           )
  end

  test "auto-edit writes the workspace; its secret paths are hidden", %{
    home: home,
    perm: perm,
    work: work
  } do
    File.write!(
      perm,
      ~s({"default": "ask", "projects": {"example-project": {"mode": "auto-edit", "secret_paths": [".env"]}}})
    )

    t = run(home, "edit", work)
    assert t.verdict =~ "work-writable"
    assert t.verdict =~ "env-hidden"
    assert File.read!(Path.join(work, ".env")) == "TOKEN=invented\n"
  end
end
