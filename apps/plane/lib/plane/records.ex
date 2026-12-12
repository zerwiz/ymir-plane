defmodule Plane.Records do
  @moduledoc """
  Plan 392 step 3: the house's durable records in the plane's database — shared jobs (plan 386), decisions (388) and
  the PR queue (391) — so nothing handed is lost across a restart and every window reads one place.

  **No third store** (392 rule 6). Each record keeps its one writer in Ymir: jobs are claims written by
  `bin/fleet/job.sh`, decisions are written by `bin/agents/decision.sh`, the PR queue is read from the forge by
  `bin/forge/delivery-queue.sh`. The plane only **reads those doors** and keeps what it read, keyed by each record's
  own id: a second read is the same row (rule 2), a job piece or a PR that leaves is kept as `gone` with when, and
  every read — good or failed — is itself a row. Writing through the plane is a later step, when Ymir's doors switch.
  """
  import Ecto.Query
  alias Plane.Repo

  @sources ~w(jobs decisions prs)

  def doors do
    rt = Plane.Ymir.runtime()

    Application.get_env(:plane, :record_doors) ||
      %{
        "jobs" => [Path.join(rt, "bin/fleet/job.sh"), "show"],
        "decisions" => [Path.join(rt, "bin/agents/decision.sh"), "list", "--all", "--json"],
        "prs" => [Path.join(rt, "bin/forge/delivery-queue.sh"), "prs", "--json"]
      }
  end

  @doc "Read every source once. Answers `[{source, :ok | :error, detail}]`."
  def read_all(now \\ DateTime.utc_now()), do: for(s <- @sources, do: read(s, now))

  def read(source, now \\ DateTime.utc_now()) when source in @sources do
    [door | args] = doors()[source]

    result =
      case System.cmd("bash", [door | args], stderr_to_stdout: false) do
        {out, 0} -> store(source, out, now)
        {out, code} -> {:error, "exit #{code}: " <> String.slice(String.trim(out), 0, 300)}
      end

    {ok, rows, detail} =
      case result do
        {:ok, n, detail} -> {true, n, detail}
        {:error, why} -> {false, nil, why}
      end

    Repo.insert_all("record_reads", [
      %{source: source, ok: ok, rows: rows, detail: detail, at: now}
    ])

    {source, if(ok, do: :ok, else: :error), detail}
  rescue
    e -> {source, :error, Exception.message(e)}
  end

  # ── the three shapes ──

  defp store("decisions", out, now) do
    with {:ok, list} when is_list(list) <- Jason.decode(out) do
      rows =
        for d <- list, is_binary(d["id"]) do
          %{
            id: d["id"],
            question: d["question"],
            status: d["status"],
            kind: d["kind"],
            recommend: d["recommend"],
            answer: d["answer"],
            asked_at: d["at"],
            raw: d,
            first_seen: now,
            last_seen: now
          }
        end

      Repo.insert_all("record_decisions", rows,
        on_conflict:
          {:replace, [:question, :status, :kind, :recommend, :answer, :raw, :last_seen]},
        conflict_target: :id
      )

      {:ok, length(rows), "#{length(rows)} decisions"}
    else
      _ -> {:error, "the decisions door did not answer JSON"}
    end
  end

  defp store("jobs", out, now) do
    pieces = Plane.Toon.rows(out, "jobs")

    rows =
      for p <- pieces do
        key = "#{p["job"]}.#{p["piece"]}"

        %{
          key: key,
          job: p["job"],
          piece: p["piece"],
          state: p["state"],
          holder: p["holder"],
          owner: p["owner"],
          raw: p,
          first_seen: now,
          last_seen: now,
          gone_at: nil
        }
      end

    Repo.insert_all("record_jobs", rows,
      on_conflict: {:replace, [:state, :holder, :owner, :raw, :last_seen, :gone_at]},
      conflict_target: :key
    )

    gone("record_jobs", Enum.map(rows, & &1.key), now)
    {:ok, length(rows), "#{length(rows)} job pieces"}
  end

  defp store("prs", out, now) do
    with {:ok, %{"prs" => list} = doc} <- Jason.decode(out) do
      rows =
        for p <- list, is_binary(p["repo"]), is_integer(p["pr"]) do
          %{
            key: "#{p["repo"]}##{p["pr"]}",
            repo: p["repo"],
            number: p["pr"],
            title: p["title"],
            state: p["state"],
            waits_on: p["waits_on"],
            updated: p["updated"],
            raw: p,
            first_seen: now,
            last_seen: now,
            gone_at: nil
          }
        end

      Repo.insert_all("record_prs", rows,
        on_conflict:
          {:replace, [:title, :state, :waits_on, :updated, :raw, :last_seen, :gone_at]},
        conflict_target: :key
      )

      # A repository the door could not read keeps its rows as they were: not seen is not gone.
      unread = List.wrap(doc["unread"])
      seen_keys = Enum.map(rows, & &1.key)
      gone("record_prs", seen_keys, now, unread)

      {:ok, length(rows),
       "#{length(rows)} open PRs" <>
         if(unread != [], do: "; unread: #{Enum.join(unread, " ")}", else: "")}
    else
      _ -> {:error, "the delivery queue did not answer JSON"}
    end
  end

  # What was present before and is not now has left (merged, closed, finished): kept, with when.
  defp gone(table, present, now, unread_repos \\ []) do
    q = from(r in table, where: is_nil(r.gone_at) and r.key not in ^present)

    q =
      if unread_repos != [] and table == "record_prs",
        do: where(q, [r], r.repo not in ^unread_repos),
        else: q

    Repo.update_all(q, set: [gone_at: now])
  end

  # ── reads ──

  def jobs,
    do:
      Repo.all(
        from r in "record_jobs",
          order_by: [r.job, r.piece],
          select:
            map(r, [
              :key,
              :job,
              :piece,
              :state,
              :holder,
              :owner,
              :first_seen,
              :last_seen,
              :gone_at
            ])
      )

  def decisions,
    do:
      Repo.all(
        from r in "record_decisions",
          order_by: r.id,
          select:
            map(r, [:id, :question, :status, :kind, :recommend, :answer, :asked_at, :last_seen])
      )

  def prs,
    do:
      Repo.all(
        from r in "record_prs",
          order_by: [r.repo, r.number],
          select:
            map(r, [
              :key,
              :repo,
              :number,
              :title,
              :state,
              :waits_on,
              :updated,
              :first_seen,
              :last_seen,
              :gone_at
            ])
      )

  def last_reads do
    Repo.all(
      from r in "record_reads",
        distinct: r.source,
        order_by: [r.source, desc: r.at],
        select: %{source: r.source, ok: r.ok, rows: r.rows, detail: r.detail, at: r.at}
    )
  end
end
