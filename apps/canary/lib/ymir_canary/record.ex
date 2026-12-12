defmodule YmirCanary.Record do
  @moduledoc """
  What a cycle leaves behind, and the one alert.

  `<state>/canary/latest.json` is the last run; `history.jsonl` is append-only. The same document is
  written where Gimlé reads (`canary-<machine>.json`); its `needs_you` list is the "Needs you" record:
  empty when all is well, one entry naming the first broken link otherwise.
  An alert is raised once per break: again only when a different link becomes the first broken one.
  """
  alias YmirCanary.{Cycle, Shell}

  def finish(cfg, run, links) do
    dir = Path.join(cfg.state, "canary")
    File.mkdir_p!(dir)
    open_file = Path.join(dir, "open.json")
    open = read(open_file)
    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    # the last link is judged by writing; the record is then rewritten so it includes that verdict
    gimle = publish(cfg, run, document(cfg, run, links, now, open))
    links = links ++ [gimle]
    doc = document(cfg, run, links, now, open)
    if gimle.state == :ok, do: publish(cfg, run, doc)

    alerted = alert(cfg, open_file, open, doc)
    File.write!(Path.join(dir, "latest.json"), JSON.encode!(doc))
    File.write!(Path.join(dir, "history.jsonl"), JSON.encode!(doc) <> "\n", [:append])
    %{links: links, broken: first_broken(links), alerted: alerted}
  end

  defp first_broken(links), do: Enum.find(links, &(&1.state == :broken))

  defp document(cfg, run, links, now, open) do
    broken = first_broken(links)

    needs =
      case broken do
        nil ->
          []

        %{link: link, detail: detail} ->
          name = to_string(link)

          [%{
            id: "canary.#{cfg.machine}.#{name}",
            entry: Cycle.entry(link),
            kind: "broken",
            link: name,
            title: "#{Cycle.titles()[link]} is broken on #{cfg.machine}",
            detail: detail,
            since: if(open["link"] == name, do: open["since"], else: now)
          }]
      end

    %{
      schema: "ymir.canary.v1",
      machine: cfg.machine,
      run: run.nonce,
      at: now,
      green: broken == nil,
      links:
        Enum.map(links, fn l ->
          %{link: l.link, entry: Cycle.entry(l.link), title: Cycle.titles()[l.link], state: l.state, detail: l.detail}
        end),
      needs_you: needs
    }
  end

  # ── where Gimlé reads: a local folder, or ssh:<user@host>:<folder> on the heart ────────────────
  defp publish(%{gimle: nil}, _run, _doc), do: broken_gimle("no place Gimlé reads is known for this seat")

  defp publish(cfg, run, doc) do
    name = "canary-#{cfg.machine}.json"
    json = JSON.encode!(doc)

    back =
      case cfg.gimle do
        "ssh:" <> rest ->
          [dest, folder] = String.split(rest, ":", parts: 2)
          file = "#{folder}/#{name}"

          script =
            "test -d '#{folder}' && echo #{Base.encode64(json)} | base64 -d > '#{file}.tmp' " <>
              "&& mv '#{file}.tmp' '#{file}' && cat '#{file}'"

          Shell.run("ssh", ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", dest, script], timeout_s: 30)

        folder ->
          file = Path.join(folder, name)

          with :ok <- File.write(file <> ".tmp", json),
               :ok <- File.rename(file <> ".tmp", file),
               do: File.read(file)
      end

    case back do
      {:ok, text} ->
        if String.contains?(text, run.nonce),
          do: %{link: :gimle, state: :ok, detail: "the result is readable where Gimlé reads"},
          else: broken_gimle("the record read back is not this run's")

      {:error, reason} ->
        broken_gimle("could not write where Gimlé reads (#{inspect(reason)})")
    end
  end

  defp broken_gimle(why), do: %{link: :gimle, state: :broken, detail: why}

  # ── one alert ──────────────────────────────────────────────────────────────────────────────────
  defp alert(_cfg, open_file, _open, %{needs_you: []}) do
    File.rm(open_file)
    false
  end

  defp alert(cfg, open_file, open, %{needs_you: [entry]}) do
    if open["link"] == entry.link do
      false
    else
      args = [cfg.notify, "--source", "engine", "--severity", "HIGH",
              "--key", entry.id, "--message", "canary: #{entry.title}: #{entry.detail}"]

      case Shell.run("bash", args, timeout_s: 60) do
        {:ok, _} ->
          if cfg.remember_alert,
            do: File.write!(open_file, JSON.encode!(%{link: entry.link, since: entry.since}))

          true

        # not marked as said, so the next cycle says it again
        {:error, reason} ->
          IO.puts(:stderr, "canary: the alert did not leave: #{reason}")
          false
      end
    end
  end

  defp read(path) do
    with {:ok, text} <- File.read(path), {:ok, %{} = map} <- JSON.decode(text) do
      map
    else
      _ -> %{}
    end
  end
end
