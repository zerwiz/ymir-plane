defmodule Plane.Runs.Process do
  @moduledoc """
  How a run's OS process is started and stopped, so that stopping it stops every child.

    * `:scope` — `systemd-run --user --scope` with the room's memory limit; stopping the scope stops the tree.
      The scope's name is the run's `session_ref`, so a plane that restarts can stop what it left behind.
    * `:group` — `setsid --wait`: the command leads its own process group; stopping it signals the group.

  `PLANE_PROCESS_MODE` (`scope` | `group`) chooses; the default is `scope` when a user systemd answers.
  """

  def mode do
    case Application.get_env(:plane, :process_mode) || System.get_env("PLANE_PROCESS_MODE") do
      m when m in ["scope", :scope] -> :scope
      m when m in ["group", :group] -> :group
      _ -> if scope_available?(), do: :scope, else: :group
    end
  end

  defp scope_available? do
    System.find_executable("systemd-run") != nil and System.get_env("XDG_RUNTIME_DIR") != nil and
      match?(
        {_, 0},
        System.cmd("systemctl", ["--user", "show-environment"], stderr_to_stdout: true)
      )
  rescue
    _ -> false
  catch
    _, _ -> false
  end

  def scope_name(run_id), do: "plane-run-#{run_id}.scope"

  @doc "The argv to spawn, and the session_ref to record."
  def wrap(argv, run_id, memory_max, cpu_quota \\ nil) do
    case mode() do
      :scope ->
        name = scope_name(run_id)

        # A run takes a smaller share of the CPU than the desk (CPUWeight 50 of 100), and its quota when the room has one.
        cpu =
          ["-p", "CPUWeight=" <> System.get_env("PLANE_RUN_CPU_WEIGHT", "50")] ++
            if(cpu_quota, do: ["-p", "CPUQuota=" <> cpu_quota], else: [])

        {[
           "systemd-run",
           "--user",
           "--scope",
           "--quiet",
           "--collect",
           "--unit=" <> name,
           "-p",
           "MemoryMax=" <> memory_max
         ] ++
           cpu ++ ["--"] ++ argv, name}

      :group ->
        {["setsid", "--wait"] ++ argv, nil}
    end
  end

  @doc "Stop a run's process tree: by its scope when it has one, else by its group."
  def stop(os_pid, session_ref) do
    if is_binary(session_ref) and String.ends_with?(session_ref, ".scope") do
      System.cmd("systemctl", ["--user", "kill", "--signal=KILL", session_ref],
        stderr_to_stdout: true
      )

      System.cmd("systemctl", ["--user", "stop", session_ref], stderr_to_stdout: true)
    end

    if is_integer(os_pid) do
      # setsid forked: the group leader is the wrapper's child.
      {kids, _} = System.cmd("pgrep", ["-P", Integer.to_string(os_pid)], stderr_to_stdout: true)

      for k <- String.split(kids, "\n", trim: true) do
        System.cmd("kill", ["-KILL", "--", "-" <> k], stderr_to_stdout: true)
      end

      System.cmd("kill", ["-KILL", Integer.to_string(os_pid)], stderr_to_stdout: true)
    end

    :ok
  rescue
    _ -> :ok
  end
end
