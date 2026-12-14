defmodule YmirCanary.Cycle do
  @moduledoc """
  One cycle: the services, then the errand's road, then the record. Every link is a supervised task with
  its own deadline, so a link that hangs or crashes is a broken link, never a dead canary.
  """
  alias YmirCanary.{Probes, Record, Road}

  @services [
    arm: "the arm",
    bridge: "the well bridge",
    doors: "the record doors",
    honcho: "honcho",
    home: "the home door"
  ]

  @road [
    dispatch: "dispatch (eindri-start)",
    work: "the Eindri's work",
    report: "the report (reply.sh)",
    wake: "the helm's wake queue",
    pr: "the pull request",
    brief: "the request brief reaching the judge",
    review: "the heart's review",
    merge: "the merge"
  ]

  def titles, do: Map.new(@services ++ @road ++ [gimle: "the record Gimlé reads"])

  # the catalogue entry each link proves (docs/features/_catalogue/entries/<id>.md): a row of the record
  # is evidence for that feature, so the ID is what a reader of the history joins on
  @entries %{
    arm: "02-112-the-helm-knows-itself",
    bridge: "06-069-runtime-the-well-answers-on-every-role-a-pho",
    doors: "01-011-memory-the-well-door-for-every-harness",
    honcho: "01-003-memory-the-well-mimirsbrunn-engram-one-long-",
    home: "02-143-the-home-lives-on-the-heart",
    dispatch: "02-114-hand-a-brief-to-a-worker",
    work: "00-008-workers-eindri-isolated-sub-agents-complex-w",
    report: "02-119-a-reply-names-its-message",
    wake: "00-019-operate-the-seats-and-the-arm-panes-in-eith",
    pr: "02-131-the-push-road",
    brief: "02-089-the-review-loop-a-pr-that-arrives-is-ju",
    review: "02-089-the-review-loop-a-pr-that-arrives-is-ju",
    merge: "02-091-the-judge-merges-every-pr-reviewed-an-approval",
    gimle: "02-124-fleet-canary"
  }

  def entry(link), do: Map.fetch!(@entries, link)

  def run(cfg, opts \\ []) do
    run = new_run(cfg)
    Road.claim(cfg, run)
    services = Enum.map(@services, fn {name, _} -> service(cfg, name) end)
    # a dead arm cannot be woken: the road is not driven into it
    arm_ok? = Enum.any?(services, &match?(%{link: :arm, state: :ok}, &1))
    deliver? = Keyword.get_lazy(opts, :deliver, fn -> deliver?(cfg) end)

    {road, run} = drive(cfg, run, arm_ok?, deliver?)
    Road.cleanup(cfg, run)
    Record.finish(cfg, run, services ++ road)
  end

  defp new_run(cfg) do
    stamp = Calendar.strftime(DateTime.utc_now(), "%Y%m%d%H%M%S")

    %{
      id: "canary-#{cfg.seat_key}-#{stamp}",
      stamp: stamp,
      nonce: "#{stamp}-#{System.unique_integer([:positive])}"
    }
  end

  # every hour by default; N means the pull request links run every Nth hour, 0 never
  defp deliver?(%{deliver_every: 0}), do: false
  defp deliver?(cfg), do: rem(div(System.os_time(:second), 3600), cfg.deliver_every) == 0

  defp service(cfg, name) do
    result(name, guarded(cfg.probe_timeout_ms, fn -> Probes.check(name, cfg) end))
  end

  defp drive(cfg, run, arm_ok?, deliver?) do
    {rows, run, _} =
      Enum.reduce(@road, {[], run, nil}, fn {name, _}, {rows, run, stopped} ->
        cond do
          not arm_ok? ->
            {[skipped(name, "the arm is down") | rows], run, stopped}

          match?({:held, _}, stopped) ->
            {[skipped(name, "after the hold at #{elem(stopped, 1)}") | rows], run, stopped}

          stopped ->
            {[skipped(name, "after the break at #{stopped}") | rows], run, stopped}

          name in [:pr, :brief, :review, :merge] and not deliver? ->
            {[skipped(name, "not this run") | rows], run, stopped}

          true ->
            deadline = Map.fetch!(cfg, String.to_existing_atom("#{name}_timeout_ms"))

            # a link that keeps its own deadline says why; this one is the backstop behind it
            grace = if name == :review, do: 150_000, else: 0

            case guarded(deadline + grace, fn -> apply(Road, name, [cfg, run]) end) do
              {:ok, detail, next} -> {[result(name, {:ok, detail}) | rows], next, nil}
              # held on purpose: not broken, and nothing after it is driven
              {:off, _} = held -> {[result(name, held) | rows], run, {:held, name}}
              {:error, _} = error -> {[result(name, error) | rows], salvage(cfg, run, name), name}
            end
        end
      end)

    {Enum.reverse(rows), run}
  end

  # a dispatch that failed or hung may still have seated a worker: find its worktree so it is closed
  defp salvage(cfg, run, :dispatch) do
    case Road.meta(cfg, run.id) do
      %{"worktree" => tree} -> Map.put(run, :worktree, tree)
      _ -> run
    end
  end

  defp salvage(_cfg, run, _), do: run

  defp guarded(timeout, fun) do
    task = Task.Supervisor.async_nolink(YmirCanary.Checks, fun)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, answer} -> answer
      {:exit, reason} -> {:error, "the check crashed: #{reason |> inspect() |> String.slice(0, 200)}"}
      nil -> {:error, "nothing within #{div(timeout, 1000)}s"}
    end
  end

  defp result(name, {:ok, detail}), do: %{link: name, state: :ok, detail: detail}
  defp result(name, {:error, reason}), do: %{link: name, state: :broken, detail: reason}
  # the operator stopped it at the desk: not a break, and no alert
  defp result(name, {:off, detail}), do: %{link: name, state: :off, detail: detail}
  defp skipped(name, why), do: %{link: name, state: :skipped, detail: why}
end
