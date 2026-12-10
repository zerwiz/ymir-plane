defmodule YmirCanary do
  @moduledoc "The end-to-end canary (plan 392): every link of the fleet's road, proven every hour."

  @doc "The run as lines a person reads."
  def report(%{links: links, broken: broken, alerted: alerted}) do
    rows =
      Enum.map_join(links, "\n", fn l ->
        "  #{String.pad_trailing(to_string(l.state), 8)} #{String.pad_trailing(to_string(l.link), 9)} #{l.detail}"
      end)

    verdict =
      case broken do
        nil -> "GREEN: no link is broken"
        %{link: link} -> "BROKEN at #{link}" <> if(alerted, do: " (alert raised)", else: " (no new alert)")
      end

    "canary #{DateTime.utc_now() |> DateTime.truncate(:second)}\n#{rows}\n#{verdict}"
  end
end
