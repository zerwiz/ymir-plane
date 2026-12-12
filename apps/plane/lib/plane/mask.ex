defmodule Plane.Mask do
  @moduledoc """
  Masks secret shapes in text before it is stored as an event (plan 259 §4.3). It catches the common token shapes;
  it is a net under the real rule, which is that a run is never handed a secret it does not need.
  """

  # Whole-token shapes: the match is replaced.
  @tokens [
    ~r/\b(?:sk|rk|pk)-[A-Za-z0-9_\-]{16,}/,
    ~r/\bgh[pousr]_[A-Za-z0-9]{20,}/,
    ~r/\bgithub_pat_[A-Za-z0-9_]{20,}/,
    ~r/\bxox[abprs]-[A-Za-z0-9\-]{10,}/,
    ~r/\bAKIA[0-9A-Z]{16}\b/,
    ~r/\b[0-9]{8,10}:[A-Za-z0-9_\-]{35}\b/
  ]
  # Labelled values: the label is kept, the value replaced.
  @labelled [
    ~r/(?i)(bearer\s+)[A-Za-z0-9._\-]{16,}/,
    ~r/(?i)((?:password|passwd|secret|token|api[_-]?key)\s*[=:]\s*)[^\s"']{6,}/
  ]

  @spec mask(String.t()) :: String.t()
  def mask(text) when is_binary(text) do
    text = Enum.reduce(@tokens, text, &Regex.replace(&1, &2, "[masked]"))
    Enum.reduce(@labelled, text, &Regex.replace(&1, &2, "\\1[masked]"))
  end

  def mask(other), do: other

  @doc "Mask every string inside a JSON-like value."
  def deep(v) when is_binary(v), do: mask(v)
  def deep(v) when is_list(v), do: Enum.map(v, &deep/1)
  def deep(v) when is_map(v), do: Map.new(v, fn {k, x} -> {k, deep(x)} end)
  def deep(v), do: v
end
