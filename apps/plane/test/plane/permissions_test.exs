defmodule Plane.PermissionsTest do
  use ExUnit.Case, async: false
  alias Plane.Permissions

  setup do
    file = Path.join(System.tmp_dir!(), "plane-perm-#{System.unique_integer([:positive])}.json")

    File.write!(
      file,
      ~s({"default": "ask", "projects": {"tool-app": {"mode": "auto-edit", "extra_roots": ["/srv/x"], "secret_paths": [".env"]}, "open-app": {"mode": "full"}}})
    )

    Permissions.forget()

    on_exit(fn ->
      System.delete_env("FAKE_PERMISSIONS")
      Permissions.forget()
      File.rm(file)
    end)

    {:ok, perm_file: file}
  end

  test "no permissions file: the plane keeps its own setting (full, inside its walls)" do
    assert %{"mode" => "full", "from" => "no permissions file" <> _} =
             Permissions.effective("anything", nil)
  end

  test "a project's own row wins over the default; the default covers the rest", %{perm_file: f} do
    System.put_env("FAKE_PERMISSIONS", f)

    assert %{
             "mode" => "auto-edit",
             "from" => "tools.projects.tool-app",
             "extra_roots" => ["/srv/x"],
             "secret_paths" => [".env"]
           } = Permissions.effective("tool-app", nil)

    assert %{"mode" => "ask", "from" => "tools.default"} = Permissions.effective("other", nil)
  end

  test "a thread narrows, never widens; a plan he approved lets an ask thread act", %{
    perm_file: f
  } do
    System.put_env("FAKE_PERMISSIONS", f)
    assert %{"mode" => "ask"} = Permissions.effective("open-app", "plan")
    assert %{"mode" => "ask"} = Permissions.effective("tool-app", "ask")
    assert %{"mode" => "full", "from" => from} = Permissions.effective("other", "act")
    assert from =~ "a plan he approved"
    assert %{"mode" => "auto-edit"} = Permissions.effective("tool-app", "act")
  end

  test "an unreadable file narrows everything to read-only and says why", %{perm_file: f} do
    File.write!(f, "not json")
    System.put_env("FAKE_PERMISSIONS", f)
    assert %{"mode" => "read-only", "from" => from} = Permissions.effective("open-app", nil)
    assert from =~ "cannot be read"
  end
end
