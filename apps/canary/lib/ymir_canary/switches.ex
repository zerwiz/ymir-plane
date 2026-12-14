defmodule YmirCanary.Switches do
  @moduledoc """
  What the operator switched off at the desk (plan 404). Two roads, both the operator's own switch:

    1. `<state>/desk-switches.json` (service, state, by, at); where it names a service, it wins;
    2. the mark the desk's service door leaves where the services run, `~/.local/state/gimle/switched-off/<name>`,
       removed again by a start. It lives on the heart, so another seat reads it over ssh.

  A road that cannot be read says nothing: it never makes a service look off.
  """
  alias YmirCanary.Shell

  @off ["off", "stopped", "disabled", "inactive", "switched off"]

  @doc "nil when the service is not switched off, else when it was (\" since …\", or \"\")."
  def off(cfg, service) do
    case desk_file(cfg, service) do
      {:off, at} -> since(at)
      :on -> nil
      :unsaid -> mark(cfg, service)
    end
  end

  defp since(at) when is_binary(at) do
    case String.trim(at) do
      "" -> ""
      at -> " since " <> at
    end
  end

  defp since(_), do: ""

  defp desk_file(cfg, service) do
    with {:ok, text} <- File.read(Path.join(cfg.state, "desk-switches.json")),
         {:ok, doc} <- JSON.decode(text),
         %{} = row <- row(doc, service) do
      if String.downcase(to_string(row["state"])) in @off, do: {:off, row["at"]}, else: :on
    else
      _ -> :unsaid
    end
  end

  # {"services": [rows]}, a bare list of rows, or a map of service => row
  defp row(%{"services" => rows}, service), do: row(rows, service)

  defp row(rows, service) when is_list(rows),
    do: Enum.find(rows, &(is_map(&1) and (&1["service"] || &1["name"]) == service))

  defp row(%{} = rows, service), do: rows[service]
  defp row(_, _), do: nil

  defp mark(%{heart: nil} = cfg, service) do
    dir = cfg.switch_dir || Path.join(System.user_home!(), ".local/state/gimle/switched-off")

    case File.read(Path.join(dir, service)) do
      {:ok, at} -> since(at)
      _ -> nil
    end
  end

  defp mark(cfg, service) do
    dir = cfg.switch_dir || "$HOME/.local/state/gimle/switched-off"
    args = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", cfg.heart, ~s(cat "#{dir}/#{service}")]

    case Shell.run(cfg.ssh, args, timeout_s: 8) do
      {:ok, at} -> since(at)
      _ -> nil
    end
  end
end
