defmodule Plane.Runner.Sandbox do
  @moduledoc """
  The run's walls (plan 259 §6.3, §15.2 row 8). With `bwrap` the whole system is read-only, the user's home is
  hidden behind an empty folder, and only these are visible again:

    * read-only: the folders a harness needs to start (`PLANE_SANDBOX_RO`, `:`-separated; default the user's
      `.local` and `.config/mise` trees, so node and pi load)
    * writable: the run's own folder, the thread's workspace, the harness's state folder (`.pi/agent`, its
      credentials and sessions), the room's own `paths`, and the git folder of a worktree's clone

  `PLANE_SANDBOX=none` turns it off (a seat without bwrap says so in the run's first event).
  """

  def mode do
    case Application.get_env(:plane, :sandbox) || System.get_env("PLANE_SANDBOX") do
      m when m in ["none", :none] -> :none
      _ -> if System.find_executable("bwrap"), do: :bwrap, else: :none
    end
  end

  @doc "Wrap an argv. `rw` and `ro` are absolute paths; missing ones are skipped."
  def wrap(argv, %{rw: rw, ro: ro} = walls) do
    case mode() do
      :none ->
        {argv, "none"}

      :bwrap ->
        home = System.user_home!()

        ro_default =
          (System.get_env("PLANE_SANDBOX_RO") ||
             Enum.join([Path.join(home, ".local"), Path.join(home, ".config/mise")], ":"))
          |> String.split(":", trim: true)

        binds =
          Enum.flat_map(Enum.uniq(ro_default ++ ro), fn p ->
            if File.exists?(p), do: ["--ro-bind", p, p], else: []
          end) ++
            Enum.flat_map(Enum.uniq(rw), fn p ->
              if File.exists?(p), do: ["--bind", p, p], else: []
            end)

        {[
           "bwrap",
           "--die-with-parent",
           "--unshare-pid",
           "--unshare-ipc",
           "--unshare-uts",
           "--ro-bind",
           "/",
           "/",
           "--dev",
           "/dev",
           "--proc",
           "/proc",
           "--tmpfs",
           "/tmp",
           "--tmpfs",
           home
         ] ++ binds ++ hide(walls[:hide] || []) ++ ["--"] ++ argv, "bwrap"}
    end
  end

  # The project's secret paths (plan 394 `secret_paths`) are hidden inside the workspace: a folder becomes empty and
  # read-only, a file becomes empty.
  defp hide(paths) do
    Enum.flat_map(paths, fn p ->
      cond do
        File.dir?(p) -> ["--tmpfs", p, "--remount-ro", p]
        File.exists?(p) -> ["--ro-bind", "/dev/null", p]
        true -> []
      end
    end)
  end
end
