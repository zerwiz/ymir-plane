defmodule Mix.Tasks.Canary do
  @shortdoc "The fleet canary: once | probes | run"
  @moduledoc """
      mix canary once [--no-deliver] [--quiet-alert]   one full cycle; exit 1 when a link is broken
      mix canary probes                                 the long-lived services only; changes nothing
      mix canary run                                    stay up and run a cycle every hour

  `--no-deliver` skips the pull request, review and merge. `--quiet-alert` runs the alert door in
  dry-run, so a proving run does not page anybody.
  """
  use Mix.Task
  alias YmirCanary.{Clock, Config, Cycle, Probes, Road}

  @impl true
  def run(argv) do
    Mix.Task.run("app.start")
    {flags, words, _} = OptionParser.parse(argv, strict: [no_deliver: :boolean, quiet_alert: :boolean])

    case words do
      ["once"] ->
        cfg = Config.load()
        # a dry-run alert is not remembered, or the service would think the break had been said
        cfg = if flags[:quiet_alert], do: %{cfg | notify: quiet(cfg), remember_alert: false}, else: cfg
        result = Cycle.run(cfg, if(flags[:no_deliver], do: [deliver: false], else: []))
        IO.puts(YmirCanary.report(result))
        if result.broken, do: exit({:shutdown, 1})

      ["probes"] ->
        cfg = Config.load()

        states =
          for name <- [:arm, :bridge, :doors, :honcho] do
            {state, detail} = Probes.check(name, cfg)
            IO.puts("#{state}\t#{name}\t#{detail}\t#{Cycle.entry(name)}")
            state
          end

        if :error in states, do: exit({:shutdown, 1})

      ["run"] ->
        cfg = Config.load()
        for id <- Road.close_orphans(cfg), do: IO.puts("canary: closed the orphaned round #{id}")
        {:ok, _} = Clock.start_link(cfg)
        Process.sleep(:infinity)

      _ ->
        IO.puts(@moduledoc)
        exit({:shutdown, 2})
    end
  end

  defp quiet(cfg) do
    path = Path.join(System.tmp_dir!(), "canary-quiet-notify-#{System.pid()}.sh")
    File.write!(path, ~s(exec bash "#{cfg.notify}" --dry-run "$@"\n))
    path
  end
end
