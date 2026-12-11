defmodule Plane.Harness.Pi do
  @moduledoc """
  pi in RPC mode (`pi --mode rpc`): JSON lines in and out (plan 259 §15.7). The plane sends one `prompt` command
  and reads the event stream until `agent_settled`. Every provider pi reaches is reachable here; the model is
  checked against the catalogue before the run starts.
  """
  @behaviour Plane.Harness

  @impl true
  def init_state, do: %{tokens_in: 0, tokens_out: 0, last_error: nil}

  @impl true
  def argv(ctx) do
    bin = System.get_env("PLANE_PI_BIN") || "pi"

    [bin, "--mode", "rpc", "--no-extensions", "--no-prompt-templates", "--no-themes"] ++
      model_args(ctx.model) ++
      if(ctx[:context_files] == true, do: [], else: ["--no-context-files"]) ++
      session_args(ctx) ++
      Enum.flat_map(ctx[:skills] || [], &["--skill", &1]) ++
      if(ctx[:system_append] not in [nil, ""],
        do: ["--append-system-prompt", ctx.system_append],
        else: []
      )
  end

  defp model_args(nil), do: []
  defp model_args(m), do: ["--model", m]

  defp session_args(%{session_dir: dir, session_id: id}) when is_binary(dir) and is_binary(id),
    do: ["--session-dir", dir, "--session-id", id]

  defp session_args(_), do: ["--no-session"]

  @impl true
  def opening(ctx),
    do: [Jason.encode!(%{id: "plane-prompt-1", type: "prompt", message: ctx.prompt}), "\n"]

  @impl true
  def decode(line, st) do
    case Jason.decode(line) do
      {:ok, %{"type" => type} = ev} -> on(type, ev, st)
      _ -> {[], [], st}
    end
  end

  defp on("message_end", %{"message" => %{"role" => "assistant"} = m}, st) do
    text = text_of(m["content"])
    usage = m["usage"] || %{}

    st = %{
      st
      | tokens_in: st.tokens_in + (usage["input"] || 0),
        tokens_out: st.tokens_out + (usage["output"] || 0)
    }

    {events, st} =
      case {m["stopReason"], m["errorMessage"]} do
        {"error", err} ->
          {[{"agent.error", %{"summary" => short(err || "provider error"), "text" => err}}],
           %{st | last_error: err}}

        # A clean answer after pi's own retries clears the errors those retries met.
        _ ->
          {[], %{st | last_error: nil}}
      end

    msg =
      if text != "",
        do: [{"agent.message", %{"summary" => short(text), "text" => text}}],
        else: []

    {msg ++ events, [{:usage, st.tokens_in, st.tokens_out}], st}
  end

  defp on("tool_execution_start", ev, st) do
    {[
       {"tool.call",
        %{
          "tool" => ev["toolName"],
          "call" => ev["toolCallId"],
          "summary" => summary(ev["toolName"], ev["args"]),
          "args" => ev["args"]
        }}
     ], [], st}
  end

  defp on("tool_execution_end", ev, st) do
    text = text_of(get_in(ev, ["result", "content"]))

    {[
       {"tool.result",
        %{
          "tool" => ev["toolName"],
          "call" => ev["toolCallId"],
          "is_error" => ev["isError"] == true,
          "summary" => short(text),
          "text" => cap(text)
        }}
     ], [], st}
  end

  defp on("agent_settled", ev, st) do
    sig =
      cond do
        st.last_error -> [{:error, error_kind(st.last_error), st.last_error}, :settled]
        true -> [:settled]
      end

    {[{"agent.settled", %{"summary" => "the agent stopped", "aborted" => ev["aborted"] == true}}],
     sig, st}
  end

  defp on("response", %{"success" => false} = ev, st) do
    err = ev["error"] || "command refused"

    {[{"agent.error", %{"summary" => short(err), "text" => err}}],
     [{:error, :down, err}, :settled], st}
  end

  defp on("auto_retry_start", ev, st) do
    {[
       {"agent.retry",
        %{"summary" => "provider retry #{ev["attempt"]}: #{short(ev["errorMessage"] || "")}"}}
     ], [], st}
  end

  defp on("auto_retry_end", %{"success" => true}, st), do: {[], [], %{st | last_error: nil}}
  defp on(_, _, st), do: {[], [], st}

  # A provider at its limit says so in words; the lane hands the run on (§6.2).
  defp error_kind(err) do
    if Regex.match?(
         ~r/(?i)\b429\b|rate.?limit|quota|usage limit|too many requests|insufficient.?credit/,
         err
       ),
       do: :limit,
       else: :down
  end

  defp text_of(content) when is_list(content) do
    content
    |> Enum.filter(&(is_map(&1) and &1["type"] == "text"))
    |> Enum.map_join("\n", & &1["text"])
  end

  defp text_of(content) when is_binary(content), do: content
  defp text_of(_), do: ""

  defp summary("bash", %{"command" => c}), do: "run: " <> short(c)
  defp summary(tool, %{"path" => p}), do: "#{tool}: #{p}"
  defp summary(tool, %{"query" => q}), do: "#{tool}: #{short(q)}"
  defp summary(tool, %{"url" => u}), do: "#{tool}: #{u}"
  defp summary(tool, _), do: to_string(tool)

  defp short(nil), do: ""
  defp short(t), do: t |> String.split("\n", trim: true) |> List.first("") |> String.slice(0, 160)
  defp cap(t), do: String.slice(t, 0, 4000)
end
