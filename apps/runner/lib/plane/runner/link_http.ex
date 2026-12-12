defmodule Plane.Runner.Link.Http do
  @moduledoc """
  The runner's road to a plane on another seat: HTTP over the tailnet, `Authorization: Bearer` with the runner
  token (never a public road, never a tunnel to a hall). Every report is written to the outbox on disk first and
  sent in order by `Plane.Runner.Outbox`; a seat that loses the plane keeps working, and its reports arrive when the
  road returns. Each report carries its request id, so a resend after a lost answer is done once.
  """
  @behaviour Plane.Runner.Link
  alias Plane.Runner.Outbox

  def url, do: System.get_env("PLANE_URL") || "http://127.0.0.1:3897"

  def token do
    case System.get_env("PLANE_RUNNER_TOKEN_FILE") do
      f when is_binary(f) and f != "" -> f |> File.read!() |> String.trim()
      _ -> System.get_env("PLANE_RUNNER_TOKEN") || ""
    end
  end

  @impl true
  def claim(seat, n) do
    case post("/api/v1/runner/claim", %{seat: seat, n: n, executor: Plane.Runner.executor()}) do
      {:ok, %{"orders" => orders}} -> orders
      _ -> []
    end
  end

  @impl true
  def event(thread_id, run_id, type, data, request_id),
    do:
      Outbox.put(%{
        "op" => "event",
        "thread_id" => thread_id,
        "run_id" => run_id,
        "type" => type,
        "data" => data,
        "request_id" => request_id
      })

  @impl true
  def note(run_id, changes),
    do:
      Outbox.put(%{
        "op" => "note",
        "run_id" => run_id,
        "changes" => changes,
        "request_id" => "note-#{run_id}-#{System.unique_integer([:positive, :monotonic])}"
      })

  @impl true
  def finish(run_id, result),
    do:
      Outbox.put(%{
        "op" => "finish",
        "run_id" => run_id,
        "result" => result,
        "request_id" => "finish-#{run_id}"
      })

  @impl true
  def recover(ids),
    do:
      Outbox.put(%{
        "op" => "recover",
        "run_ids" => ids,
        "request_id" => "recover-#{Enum.join(ids, "-")}"
      })

  @impl true
  def heartbeat(ids, status \\ %{}) do
    case post("/api/v1/runner/heartbeat", %{run_ids: ids, status: status}) do
      {:ok, %{"stops" => stops}} when is_list(stops) -> stops
      _ -> []
    end
  end

  @doc "Send one outbox entry. `:ok` means the plane took it (or had it already)."
  def deliver(%{"op" => op} = entry) do
    case post("/api/v1/runner/report", Map.put(entry, "op", op)) do
      {:ok, _} -> :ok
      {:error, {:status, s, _}} when s in 400..499 and s not in [401, 403, 408, 429] -> :drop
      other -> {:error, other}
    end
  end

  def post(path, body) do
    :ok = ensure_started()

    headers = [
      {~c"authorization", ~c"Bearer " ++ to_charlist(token())},
      {~c"x-bilskirnir-actor", ~c"runner"}
    ]

    req = {to_charlist(url() <> path), headers, ~c"application/json", Jason.encode!(body)}

    case :httpc.request(:post, req, [timeout: 10_000, connect_timeout: 4_000],
           body_format: :binary
         ) do
      {:ok, {{_, s, _}, _, resp}} when s in 200..299 -> {:ok, Jason.decode!(resp)}
      {:ok, {{_, s, _}, _, resp}} -> {:error, {:status, s, resp}}
      {:error, e} -> {:error, e}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp ensure_started do
    {:ok, _} = Application.ensure_all_started(:inets)
    :ok
  end
end
