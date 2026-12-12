defmodule Plane.Harness do
  @moduledoc """
  One harness adapter (plan 259 §6.1): how to start it, what to send it, and how its output becomes the plane's
  events. An adapter is pure: the runner owns the process, the sandbox and the clock.

  `decode/2` turns one output line into `{events, signals, state}`. Events are `{type, data}` pairs the runner
  stores; signals are `:settled` (the agent will not continue on its own), `{:usage, in, out}`,
  `{:error, kind, text}` (a provider error: `:limit` or `:down`).
  """

  @type ctx :: %{
          model: String.t() | nil,
          workdir: Path.t(),
          run_dir: Path.t(),
          prompt: String.t(),
          system_append: String.t(),
          skills: [Path.t()],
          session_dir: Path.t() | nil
        }

  @callback argv(ctx()) :: [String.t()]
  @callback opening(ctx()) :: [iodata()]
  @callback decode(binary(), term()) :: {[{String.t(), map()}], [term()], term()}
  @callback init_state() :: term()
  @doc "A message for the running turn (steering, plan 259 §15.14). Optional: a harness without it cannot be steered."
  @callback steer_line(String.t()) :: iodata()
  @optional_callbacks steer_line: 1
end
