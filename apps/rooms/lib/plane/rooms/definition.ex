defmodule Plane.Rooms.Definition do
  @moduledoc """
  A room as written in the home: `<rooms>/<id>/room.yaml` (and `prompt.md` for an agent room). Plan 259 §4.1.

      id: canary
      title: The canary
      kind: command                    # agent | command
      schedule: { cron: "*/10 * * * *", timezone: Etc/UTC }   # optional: no schedule means Run now only
      command: [bin/canary.sh, --quiet] # command rooms: an argv list, or one string run by /bin/sh -c
      workdir: <a folder>              # optional (a leading tilde means the user's home); default the room's own folder
      project: ymir-platform           # optional; must be in the home's project registry
      seat: { machine: <seat>, lanes: [pi-online], needs: [web_search], timeout: 30m, memory_max: 512M }
      writer: <writer id>              # optional; one writer per room, one room per writer
      read: [<a folder>]               # agent rooms: folders the walls show read-only (the home is hidden)
      shadow: { ends: "2026-12-19", mounts: [...] }   # optional: runs beside the live job (Plane.Shadow)
      retry: { delays: [30s, 60s], pause_after: 3 }
      fresh_within: 10h

  `parse/2` never raises: a broken room is refused by name with the reason, and the others still load.
  """

  @enforce_keys [:id, :kind, :hash]
  defstruct [
    :id,
    :title,
    :kind,
    :hash,
    :dir,
    :schedule,
    :command,
    :prompt_file,
    :prompt_sha256,
    :workdir,
    :project,
    :machine,
    :writer,
    :fresh_within_s,
    :writer_def,
    :shadow,
    read: [],
    lanes: [],
    skills: [],
    context_files: false,
    secrets: [],
    paths: [],
    needs: [],
    model: nil,
    harness: nil,
    timeout_s: 1800,
    memory_max: "1G",
    cpu_quota: nil,
    heavy: false,
    retry_delays_s: [30, 60],
    pause_after: 3
  ]

  @kinds ~w(agent command)

  @spec parse(Path.t(), map() | nil) :: {:ok, %__MODULE__{}} | {:error, String.t()}
  def parse(dir, ctx \\ %{}) do
    file = Path.join(dir, "room.yaml")
    dir_id = Path.basename(dir)

    with {:ok, raw} <- read(file),
         {:ok, doc} <- yaml(raw),
         :ok <-
           expect(
             doc["id"] == dir_id,
             "id #{inspect(doc["id"])} must equal its folder #{inspect(dir_id)}"
           ),
         :ok <- expect(doc["kind"] in @kinds, "kind must be one of #{Enum.join(@kinds, ", ")}"),
         {:ok, schedule} <- schedule(doc["schedule"]),
         seat = doc["seat"] || %{},
         {:ok, timeout} <- duration(seat["timeout"] || doc["timeout"] || "30m"),
         {:ok, fresh} <- maybe_duration(doc["fresh_within"]),
         {:ok, delays, pause_after} <- retry(doc["retry"]),
         {:ok, command} <- command(doc["kind"], doc["command"]),
         {:ok, shadow} <- Plane.Shadow.parse(doc["shadow"]),
         {:ok, prompt_file, prompt_bytes} <- prompt(doc["kind"], dir, doc["prompt"]),
         :ok <- known(:project, doc["project"], ctx[:projects]),
         :ok <- known(:seat, seat["machine"], ctx[:seats]),
         :ok <- not_heavy_on_heart(seat, ctx[:seats]),
         :ok <- skills_known(List.wrap(doc["skills"])) do
      hash = :crypto.hash(:sha256, [raw, prompt_bytes || ""]) |> Base.encode16(case: :lower)

      {:ok,
       %__MODULE__{
         id: dir_id,
         title: doc["title"] || dir_id,
         kind: doc["kind"],
         hash: hash,
         dir: dir,
         schedule: schedule,
         command: command,
         prompt_file: prompt_file,
         prompt_sha256:
           prompt_bytes && :crypto.hash(:sha256, prompt_bytes) |> Base.encode16(case: :lower),
         workdir: doc["workdir"],
         project: doc["project"],
         machine: seat["machine"],
         lanes: List.wrap(seat["lanes"] || doc["lanes"]),
         needs: List.wrap(seat["needs"]),
         model: seat["model"] || doc["model"],
         harness: seat["harness"] || doc["harness"],
         writer: doc["writer"],
         context_files: doc["context_files"] == true,
         secrets:
           for(
             %{"name" => n, "file" => f} <- List.wrap(doc["secrets"]),
             do: %{"name" => n, "file" => f}
           ),
         skills: List.wrap(doc["skills"]) |> Enum.map(&to_string/1),
         paths: List.wrap(doc["paths"]) |> Enum.map(&to_string/1),
         read: List.wrap(doc["read"]) |> Enum.map(&to_string/1),
         shadow: shadow,
         timeout_s: timeout,
         memory_max: to_string(seat["memory_max"] || "1G"),
         cpu_quota: seat["cpu"] && to_string(seat["cpu"]),
         heavy: seat["heavy"] == true,
         fresh_within_s: fresh,
         retry_delays_s: delays,
         pause_after: pause_after
       }}
    end
  end

  @doc "The definition as stored in the `rooms.definition` column (JSON)."
  def to_stored(%__MODULE__{} = d) do
    d
    |> Map.from_struct()
    |> Map.update!(:schedule, fn
      nil -> nil
      s -> %{"cron" => s.source, "timezone" => s.timezone}
    end)
    |> Map.new(fn {k, v} -> {to_string(k), v} end)
  end

  @doc "Back from the stored JSON to a struct (the schedule re-parsed)."
  def from_stored(%{} = m) do
    fields = __struct__() |> Map.from_struct() |> Map.keys()

    attrs =
      for k <- fields, Map.has_key?(m, to_string(k)), into: %{} do
        {k, m[to_string(k)]}
      end

    schedule =
      case m["schedule"] do
        %{"cron" => c, "timezone" => tz} -> elem(Plane.Schedule.parse(c, tz), 1)
        _ -> nil
      end

    struct!(
      __MODULE__,
      Map.merge(attrs, %{schedule: schedule})
      |> Map.put_new(:hash, "")
      |> Map.put_new(:id, "")
      |> Map.put_new(:kind, "")
    )
  end

  # ── pieces ────────────────────────────────────────────────────────────────────────────────────

  defp read(file) do
    case File.read(file) do
      {:ok, raw} -> {:ok, raw}
      {:error, r} -> {:error, "cannot read room.yaml: #{:file.format_error(r)}"}
    end
  end

  defp yaml(raw) do
    case YamlElixir.read_from_string(raw) do
      {:ok, %{} = doc} -> {:ok, doc}
      {:ok, _} -> {:error, "room.yaml is not a mapping"}
      {:error, e} -> {:error, "room.yaml is not YAML: #{Exception.message(e)}"}
    end
  end

  defp expect(true, _), do: :ok
  defp expect(_, msg), do: {:error, msg}

  defp schedule(nil), do: {:ok, nil}

  defp schedule(%{"cron" => cron} = s) when is_binary(cron),
    do: Plane.Schedule.parse(cron, s["timezone"] || "Etc/UTC")

  defp schedule(_), do: {:error, "schedule needs a cron string"}

  defp command("command", argv) when is_list(argv) and argv != [] do
    if Enum.all?(argv, &is_binary/1),
      do: {:ok, argv},
      else: {:error, "command must be a list of strings"}
  end

  defp command("command", line) when is_binary(line) and line != "",
    do: {:ok, ["/bin/sh", "-c", line]}

  defp command("command", _), do: {:error, "a command room needs a command"}
  defp command(_, _), do: {:ok, nil}

  defp prompt("agent", dir, name) do
    name = name || "prompt.md"
    path = Path.join(dir, name)

    if Path.type(name) == :relative and not String.contains?(name, "..") do
      case File.read(path) do
        {:ok, bytes} -> {:ok, name, bytes}
        {:error, r} -> {:error, "cannot read the prompt #{name}: #{:file.format_error(r)}"}
      end
    else
      {:error, "the prompt must be a file inside the room's folder"}
    end
  end

  defp prompt(_, _, _), do: {:ok, nil, nil}

  defp retry(nil), do: {:ok, [30, 60], 3}

  defp retry(%{} = r) do
    with {:ok, delays} <- durations(r["delays"] || ["30s", "60s"]),
         n when is_integer(n) and n >= 1 <- r["pause_after"] || 3 do
      {:ok, delays, n}
    else
      {:error, _} = e -> e
      _ -> {:error, "retry.pause_after must be a whole number of at least 1"}
    end
  end

  defp retry(_), do: {:error, "retry must be a mapping"}

  defp durations(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn d, {:ok, acc} ->
      case duration(d) do
        {:ok, s} -> {:cont, {:ok, acc ++ [s]}}
        e -> {:halt, e}
      end
    end)
  end

  defp durations(_), do: {:error, "retry.delays must be a list"}

  defp maybe_duration(nil), do: {:ok, nil}
  defp maybe_duration(d), do: duration(d)

  @doc "`30s`, `10m`, `2h`, `1d`, or a number of seconds."
  def duration(n) when is_integer(n) and n > 0, do: {:ok, n}

  def duration(s) when is_binary(s) do
    case Regex.run(~r/^\s*(\d+)\s*([smhd]?)\s*$/, s) do
      [_, n, unit] ->
        {:ok,
         String.to_integer(n) *
           Map.fetch!(%{"" => 1, "s" => 1, "m" => 60, "h" => 3600, "d" => 86_400}, unit)}

      _ ->
        {:error, "bad duration #{inspect(s)}"}
    end
  end

  def duration(other), do: {:error, "bad duration #{inspect(other)}"}

  @doc "The skills the plane itself ships (priv/skills/<name>)."
  # The skills ship with the runner (they are what a run is handed); read at run time, never compiled against.
  def skill_dir(name), do: Path.join(:code.priv_dir(:runner), "skills/#{name}")

  @doc "The room's prompt, read from the home when the run is handed out."
  def prompt_text(%__MODULE__{dir: dir, prompt_file: f}) when is_binary(dir) and is_binary(f),
    do: File.read!(Path.join(dir, f))

  def prompt_text(_), do: ""

  defp skills_known(names) do
    case Enum.reject(names, &File.dir?(skill_dir(to_string(&1)))) do
      [] -> :ok
      missing -> {:error, "unknown skill(s): #{Enum.join(missing, ", ")}"}
    end
  end

  # Heavy work is never placed on the heart (plan 411, plan 409).
  defp not_heavy_on_heart(%{"heavy" => true, "machine" => m}, seats)
       when is_binary(m) and is_map(seats) do
    roles = get_in(seats, [m, :roles]) || []

    if "heart" in roles,
      do:
        {:error,
         "a heavy room is never placed on the heart (#{m}); place it on a forge or dev seat"},
      else: :ok
  end

  defp not_heavy_on_heart(%{"heavy" => true}, _),
    do: {:error, "a heavy room must name its seat (seat.machine), and never the heart"}

  defp not_heavy_on_heart(_, _), do: :ok

  defp known(_what, nil, _), do: :ok

  # With no registry to read (an empty home), nothing can be checked: the loader says so once, it does not refuse.
  defp known(_what, _name, nil), do: :ok
  defp known(_what, _name, list) when map_size(list) == 0, do: :ok

  defp known(what, name, list) do
    if Map.has_key?(list, name),
      do: :ok,
      else:
        {:error,
         "#{what} #{inspect(name)} is not in the home's #{if what == :project, do: "project registry", else: "fleet registry"}"}
  end
end
