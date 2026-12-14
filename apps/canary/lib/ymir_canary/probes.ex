defmodule YmirCanary.Probes do
  @moduledoc "The long-lived services. Each answers {:ok, detail} or {:error, reason in plain words}."
  alias YmirCanary.{Shell, Switches}

  # the links the desk can switch off, and the service each one stands on
  @switched %{honcho: "honcho"}

  @doc "A link's probe, read against the operator's switches: a switched-off link is {:off, detail}, never broken."
  def check(name, cfg) do
    with {:error, _} = broken <- apply(__MODULE__, name, [cfg]) do
      case @switched[name] && Switches.off(cfg, @switched[name]) do
        nil -> broken
        since -> {:off, "switched off at the desk" <> since}
      end
    end
  end

  @doc """
  The arm is held only when somebody can receive a wake: a live holder, a fresh heartbeat, AND a live
  session. A lease that says session=none looks held and wakes nobody.
  """
  def arm(cfg) do
    case File.read(Path.join(cfg.state, ".arm.lease")) do
      {:ok, text} ->
        lease = parse_lease(text)

        with :ok <- holder_alive(lease),
             :ok <- same_process(lease),
             {:ok, age} <- fresh(lease, cfg.heartbeat_stale_s),
             :ok <- session_alive(lease) do
          {:ok, "held by pid #{lease["pid"]}, session #{lease["session"]}, heartbeat #{age}s"}
        end

      {:error, _} ->
        {:error, "there is no arm lease: nobody holds the arm"}
    end
  end

  defp parse_lease(text) do
    for field <- String.split(text), [k, v] <- [String.split(field, "=", parts: 2)], into: %{}, do: {k, v}
  end

  defp holder_alive(%{"pid" => pid}) do
    if alive?(pid), do: :ok, else: {:error, "the arm holder (pid #{pid}) is not running"}
  end

  defp holder_alive(_), do: {:error, "the arm lease names no holder"}

  # a reused pid is caught by its start time (field 22 of /proc/<pid>/stat)
  defp same_process(%{"pid" => pid, "starttime" => recorded}) do
    case File.read("/proc/#{pid}/stat") do
      {:ok, stat} ->
        now = stat |> String.split(") ") |> List.last() |> String.split() |> Enum.at(19)

        if now == recorded,
          do: :ok,
          else: {:error, "pid #{pid} is now a different process: the lease is a leftover"}

      _ ->
        :ok
    end
  end

  defp same_process(_), do: :ok

  defp fresh(lease, limit) do
    case Integer.parse(lease["heartbeat"] || "") do
      {beat, ""} ->
        age = max(System.os_time(:second) - beat, 0)
        if age <= limit, do: {:ok, age}, else: {:error, "the arm's heartbeat is #{age}s old"}

      _ ->
        {:error, "the arm lease carries no heartbeat"}
    end
  end

  defp session_alive(%{"session" => session}) when session not in ["none", ""] do
    if alive?(session),
      do: :ok,
      else: {:error, "the arm is held but its session (pid #{session}) is gone: no wake can be read"}
  end

  defp session_alive(_), do: {:error, "the arm is held with session=none: reports wake nobody"}

  defp alive?(pid) do
    Regex.match?(~r/^[1-9][0-9]*$/, pid) and
      match?({_, 0}, System.cmd("kill", ["-0", pid], stderr_to_stdout: true))
  end

  def bridge(cfg) do
    with {:ok, _} <- get(cfg.bridge_url, "the well bridge"), do: {:ok, "the well bridge answers"}
  end

  def doors(cfg) do
    with {:ok, body} <- get(cfg.doors_url, "the record doors") do
      case JSON.decode(body) do
        {:ok, %{"upstreams" => ups}} when map_size(ups) > 0 ->
          case for({name, %{"state" => s}} <- ups, s != "ok", do: "#{name} is #{s}") do
            [] -> {:ok, "all #{map_size(ups)} record doors are ok"}
            bad -> {:error, "record doors: " <> Enum.join(bad, ", ")}
          end

        _ ->
          {:error, "the record doors answered without a list of doors"}
      end
    end
  end

  def honcho(%{honcho_url: nil}), do: {:error, "no honcho address: the fleet registry names no reachable heart"}

  def honcho(cfg) do
    with {:ok, _} <- get(cfg.honcho_url, "honcho"), do: {:ok, "honcho answers"}
  end

  @doc """
  The home (plan 126): a write from this seat lands on the heart within this cycle, nothing waits in
  the journal, and the seat's backup is fresh. The door says which in one sentence; a fleet that has
  not switched the door on passes.
  """
  def home(cfg) do
    case Shell.run("bash", [cfg.home_door, "check"], timeout_s: 15) do
      {:ok, said} -> {:ok, last_line(said)}
      {:error, reason} -> {:error, last_line(to_string(reason))}
    end
  end

  defp last_line(text), do: text |> String.trim() |> String.split("\n") |> List.last()

  defp get(url, what) do
    request = {String.to_charlist(url), []}
    options = [timeout: 8_000, connect_timeout: 5_000]

    case :httpc.request(:get, request, options, body_format: :binary) do
      {:ok, {{_, 200, _}, _, body}} -> {:ok, body}
      {:ok, {{_, code, _}, _, _}} -> {:error, "#{what} answered HTTP #{code}"}
      {:error, _} -> {:error, "#{what} does not answer"}
    end
  end
end
