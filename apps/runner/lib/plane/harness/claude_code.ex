defmodule Plane.Harness.ClaudeCode do
  @moduledoc """
  Claude Code, headless (`claude -p` with stream-JSON in and out): a job lane a room may name (plan 259 §15.7), with
  its own subscription, limits and tools. The model comes from the catalogue as `anthropic/<id>`; the harness is
  given `<id>`. It runs inside the run's walls, so it may act without asking (`bypassPermissions`).
  """
  @behaviour Plane.Harness

  @impl true
  def init_state, do: %{tokens_in: 0, tokens_out: 0, tools: %{}}

  @impl true
  def argv(ctx) do
    bin = System.get_env("PLANE_CLAUDE_BIN") || "claude"

    [
      bin,
      "-p",
      "--input-format",
      "stream-json",
      "--output-format",
      "stream-json",
      "--verbose",
      "--permission-mode",
      "bypassPermissions"
    ] ++
      if(ctx.model, do: ["--model", ctx.model |> String.split("/") |> List.last()], else: []) ++
      if(ctx[:system_append] not in [nil, ""],
        do: ["--append-system-prompt", ctx.system_append],
        else: []
      )
  end

  @impl true
  def opening(ctx) do
    [
      Jason.encode!(%{
        type: "user",
        message: %{role: "user", content: [%{type: "text", text: ctx.prompt}]}
      }),
      "\n"
    ]
  end

  # With stream-JSON input a user message sent during the turn is taken up before the next step.
  @impl true
  def steer_line(text),
    do: [
      Jason.encode!(%{
        type: "user",
        message: %{role: "user", content: [%{type: "text", text: text}]}
      }),
      "\n"
    ]

  @impl true
  def decode(line, st) do
    case Jason.decode(line) do
      {:ok, %{"type" => type} = ev} -> on(type, ev, st)
      _ -> {[], [], st}
    end
  end

  defp on("assistant", %{"message" => %{"content" => content}}, st) when is_list(content) do
    {events, st} =
      Enum.reduce(content, {[], st}, fn
        %{"type" => "text", "text" => t}, {acc, st} when t != "" ->
          {acc ++ [{"agent.message", %{"summary" => short(t), "text" => t}}], st}

        %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}, {acc, st} ->
          {acc ++
             [
               {"tool.call",
                %{
                  "tool" => name,
                  "call" => id,
                  "summary" => summary(name, input),
                  "args" => input
                }}
             ], put_in(st, [:tools, id], name)}

        _, acc ->
          acc
      end)

    {events, [], st}
  end

  defp on("user", %{"message" => %{"content" => content}}, st) when is_list(content) do
    events =
      for %{"type" => "tool_result"} = r <- content do
        text = text_of(r["content"])

        {"tool.result",
         %{
           "tool" => st.tools[r["tool_use_id"]],
           "call" => r["tool_use_id"],
           "is_error" => r["is_error"] == true,
           "summary" => short(text),
           "text" => String.slice(text, 0, 4000)
         }}
      end

    {events, [], st}
  end

  defp on("result", ev, st) do
    usage = ev["usage"] || %{}

    i =
      (usage["input_tokens"] || 0) + (usage["cache_read_input_tokens"] || 0) +
        (usage["cache_creation_input_tokens"] || 0)

    o = usage["output_tokens"] || 0
    st = %{st | tokens_in: i, tokens_out: o}
    text = ev["result"] || ev["subtype"] || ""

    sig =
      if ev["is_error"] == true or ev["subtype"] not in [nil, "success"],
        do: [{:usage, i, o}, {:error, kind(text), text}, :settled],
        else: [{:usage, i, o}, :settled]

    {[
       {"agent.settled",
        %{"summary" => "the agent stopped (#{ev["subtype"]})", "cost_usd" => ev["total_cost_usd"]}}
     ], sig, st}
  end

  defp on(_, _, st), do: {[], [], st}

  defp kind(text), do: Plane.Limits.kind(text)

  defp text_of(c) when is_binary(c), do: c

  defp text_of(c) when is_list(c),
    do:
      c
      |> Enum.filter(&(is_map(&1) and &1["type"] == "text"))
      |> Enum.map_join("\n", & &1["text"])

  defp text_of(_), do: ""

  defp summary("Bash", %{"command" => c}), do: "run: " <> short(c)
  defp summary(tool, %{"file_path" => p}), do: "#{tool}: #{p}"
  defp summary(tool, %{"query" => q}), do: "#{tool}: #{short(q)}"
  defp summary(tool, %{"url" => u}), do: "#{tool}: #{u}"
  defp summary(tool, _), do: to_string(tool)

  defp short(t), do: t |> String.split("\n", trim: true) |> List.first("") |> String.slice(0, 160)
end
