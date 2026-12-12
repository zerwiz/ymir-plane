defmodule Plane.Shadow do
  @moduledoc """
  A room in **shadow** (plan 259 §9.2, §12 phases 4–8): it runs beside the job that does the work today, for a set
  number of days, and must never write that job's live record. Its surroundings change, never its prompt or command:

      shadow:
        ends: "2026-12-19"                       # the day its days in shadow end (a label; the switch is the operator's)
        mounts:                                  # optional
          - live: <live folder>                  # the folder the run believes it writes
            shadow: <shadow folder>              # what it writes instead
            seed: [news.json]                    # copied from live into shadow before each run

  With mounts, the run is walled (`bwrap`) and each shadow folder is mounted over its live one, so the run's own
  paths, unchanged, land in the shadow. A shadow room that cannot be walled does not run (`shadow_unwalled`).
  Before each seed the file the last run left is kept under `<shadow>/.history/` (the newest #{50} per file), so the
  days in shadow can be read side by side with the live record afterwards.

  A shadow room's writer must name a record inside a shadow folder and carry the `shadow_walls` proof: a plane that
  does not know shadows refuses that proof, so such a room can never run unwalled on an older plane.
  """

  @keep 50

  @doc "Parse the `shadow` key of a room. `{:ok, nil | map}` or `{:error, why}`."
  def parse(nil), do: {:ok, nil}

  def parse(%{} = s) do
    with {:ok, ends} <- ends(s["ends"]),
         {:ok, mounts} <- mounts(s["mounts"] || []) do
      {:ok, %{"ends" => ends, "mounts" => mounts}}
    end
  end

  def parse(_), do: {:error, "shadow must be a mapping with ends (and optional mounts)"}

  defp ends(d) when is_binary(d) do
    case Date.from_iso8601(d) do
      {:ok, _} -> {:ok, d}
      _ -> {:error, "shadow.ends must be a date (YYYY-MM-DD), got #{inspect(d)}"}
    end
  end

  defp ends(%Date{} = d), do: {:ok, Date.to_iso8601(d)}
  defp ends(other), do: {:error, "shadow.ends must be a date (YYYY-MM-DD), got #{inspect(other)}"}

  defp mounts(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn m, {:ok, acc} ->
      case mount(m) do
        {:ok, m} -> {:cont, {:ok, acc ++ [m]}}
        e -> {:halt, e}
      end
    end)
    |> case do
      {:ok, ms} -> overlapping(ms)
      e -> e
    end
  end

  defp mounts(_), do: {:error, "shadow.mounts must be a list"}

  defp mount(%{"live" => live, "shadow" => shadow} = m)
       when is_binary(live) and is_binary(shadow) do
    seed = List.wrap(m["seed"]) |> Enum.map(&to_string/1)
    {l, s} = {full(live), full(shadow)}

    cond do
      Path.type(l) != :absolute or Path.type(s) != :absolute ->
        {:error, "shadow.mounts: live and shadow must be absolute (or start with ~/)"}

      inside?(l, s) or inside?(s, l) ->
        {:error,
         "shadow.mounts: the shadow #{shadow} and the live #{live} must not hold each other"}

      Enum.any?(seed, &(&1 in ["", ".", ".."] or String.contains?(&1, "/"))) ->
        {:error, "shadow.mounts: a seed is a plain file name in the live folder"}

      true ->
        {:ok, %{"live" => live, "shadow" => shadow, "seed" => seed}}
    end
  end

  defp mount(_), do: {:error, "shadow.mounts: each needs live and shadow"}

  defp overlapping(ms) do
    paths = Enum.flat_map(ms, &[full(&1["live"]), full(&1["shadow"])])

    clash =
      for a <- paths, b <- paths, a != b, inside?(a, b), do: {a, b}

    if clash == [], do: {:ok, ms}, else: {:error, "shadow.mounts: two mounts hold each other"}
  end

  @doc "Is `path` the folder `dir` or inside it?"
  def inside?(path, dir) do
    p = full(path)
    d = full(dir)
    p == d or String.starts_with?(p, String.trim_trailing(d, "/") <> "/")
  end

  defp full(p), do: p |> Plane.Home.expand() |> Path.expand()

  @doc "The room's mounts, or `[]`."
  def mounts_of(%{shadow: %{"mounts" => ms}}) when is_list(ms), do: ms
  def mounts_of(_), do: []

  @doc "Does the room need walls for its shadow?"
  def walled?(d), do: mounts_of(d) != []

  @doc """
  A shadow room's writer must write inside a shadow folder and carry the `shadow_walls` proof.
  `nil` when it does; else the reason the room is refused.
  """
  def writer_problem(d, writer) do
    ms = mounts_of(d)

    cond do
      ms == [] or is_nil(writer) ->
        nil

      not Enum.any?(ms, &inside?(writer["record_key"], &1["shadow"])) ->
        "a shadow room's writer must name its shadow record (inside #{Enum.map_join(ms, ", ", & &1["shadow"])}), never the live one"

      Enum.any?(ms, &inside?(writer["record_key"], &1["live"])) ->
        "a shadow room's writer names a record inside a live folder"

      not Enum.any?(List.wrap(writer["proof"]), &Map.has_key?(&1, "shadow_walls")) ->
        "a shadow room's writer must carry the proof shadow_walls: true"

      true ->
        nil
    end
  end

  @doc """
  Before a run: make each shadow folder, keep what the last run left, and seed it from the live folder.
  Answers `{:ok, [{shadow, live}]}` (absolute paths, to mount shadow over live) or `{:error, why}`.
  """
  def prepare(d, run_id) do
    ms = mounts_of(d)

    try do
      binds =
        for m <- ms do
          live = full(m["live"])
          shadow = full(m["shadow"])
          # The live folder is never made or written here: it is only read, to seed.
          File.mkdir_p!(shadow)

          for name <- m["seed"] do
            keep(shadow, name, run_id)
            src = Path.join(live, name)
            dst = Path.join(shadow, name)

            if File.regular?(src), do: File.cp!(src, dst), else: File.rm(dst)
          end

          {shadow, live}
        end

      {:ok, binds}
    rescue
      e -> {:error, "the shadow could not be prepared: " <> Exception.message(e)}
    end
  end

  defp keep(shadow, name, run_id) do
    last = Path.join(shadow, name)

    if File.regular?(last) do
      hist = Path.join(shadow, ".history")
      File.mkdir_p!(hist)
      stamp = DateTime.utc_now() |> DateTime.to_iso8601(:basic) |> String.replace(~r/\.\d+/, "")
      File.cp!(last, Path.join(hist, "#{stamp}-r#{run_id}-#{name}"))

      hist
      |> File.ls!()
      |> Enum.filter(&String.ends_with?(&1, "-" <> name))
      |> Enum.sort()
      |> Enum.drop(-@keep)
      |> Enum.each(&File.rm(Path.join(hist, &1)))
    end
  end

  @doc "bwrap's arguments that mount each shadow over its live folder (after the walls' own binds)."
  def bind_args(binds), do: Enum.flat_map(binds, fn {s, l} -> ["--bind", s, l] end)

  @doc """
  The walls for a shadow `command` room: the whole system read-only (the home stays readable, a command room needs
  it), `/tmp` private, and only the shadow folders writable, each over its live folder. A write anywhere else fails.
  """
  def wrap_command(argv, binds) do
    [
      "bwrap",
      "--die-with-parent",
      "--ro-bind",
      "/",
      "/",
      "--dev",
      "/dev",
      "--proc",
      "/proc",
      "--tmpfs",
      "/tmp"
    ] ++
      bind_args(binds) ++ ["--"] ++ argv
  end

  @doc """
  Can this seat build walls? `:ok`, or `{:error, why}`. `PLANE_SANDBOX=none` (or the `:sandbox` setting `:none`) says
  no; else `bwrap` must be there **and work**: a system that restricts user namespaces (Ubuntu 24.04's AppArmor
  default) has bwrap installed but refuses it, and a shadow run must never start and then crash on that. The probe's
  answer is kept for ten minutes.
  """
  def wall_check do
    case Application.get_env(:plane, :shadow_walls) || Application.get_env(:plane, :sandbox) ||
           System.get_env("PLANE_SANDBOX") do
      m when m in ["none", :none] ->
        {:error, "walls are turned off on this seat (PLANE_SANDBOX=none)"}

      _ ->
        probe()
    end
  end

  def can_wall?, do: wall_check() == :ok

  @probe_s 600

  defp probe do
    exe = System.find_executable("bwrap")
    now = System.monotonic_time(:second)

    case :persistent_term.get({__MODULE__, :probe}, nil) do
      {^exe, at, answer} when now - at < @probe_s ->
        answer

      _ ->
        answer =
          if exe do
            case System.cmd(exe, ["--ro-bind", "/", "/", "--dev", "/dev", "--", "true"],
                   stderr_to_stdout: true
                 ) do
              {_, 0} ->
                :ok

              {out, code} ->
                {:error, "bwrap is refused on this seat (exit #{code}: #{String.trim(out)})"}
            end
          else
            {:error, "bwrap is not installed on this seat"}
          end

        :persistent_term.put({__MODULE__, :probe}, {exe, now, answer})
        answer
    end
  rescue
    e -> {:error, "bwrap could not be tried: " <> Exception.message(e)}
  end

  @doc "The event a shadow run writes first, so every reader sees it is a shadow."
  def note(d, binds) do
    %{
      "summary" =>
        "SHADOW until #{d.shadow["ends"]}: " <>
          case binds do
            [] -> "this run writes no live record"
            _ -> Enum.map_join(binds, "; ", fn {s, l} -> "#{l} is #{s} for this run" end)
          end,
      "ends" => d.shadow["ends"],
      "mounts" => Enum.map(binds, fn {s, l} -> %{"live" => l, "shadow" => s} end)
    }
  end
end
