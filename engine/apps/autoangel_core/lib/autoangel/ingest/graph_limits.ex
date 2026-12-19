defmodule Autoangel.Ingest.GraphLimits do
  @moduledoc """
  The min and max of a graph, for the range check of Angelweb-style probes.

  A probe that carries `min_value` or `max_value` sets them. A later probe that
  leaves them out is checked against the last ones this Engine saw. They are kept
  in memory only, so after a restart the first probe without limits is not
  checked until one with limits arrives.

  `check/2` answers the text of the event Angelweb wrote ("Value 912 is above
  max_value 500.0"), or `nil` when the value is inside the limits or the graph has
  none. A value equal to a limit is inside.
  """

  @type limits :: %{min_value: float() | nil, max_value: float() | nil}

  @doc "Remembers the limits a probe carried. A key the probe left out keeps its value."
  @spec remember(%{required(:name) => String.t(), optional(atom()) => term()}) :: :ok
  def remember(%{name: name} = meta) do
    given = Map.take(meta, [:min_value, :max_value])

    if map_size(given) > 0 do
      current = limits(name)
      updated = Map.merge(current, given)
      if updated != current, do: :persistent_term.put(key(name), updated)
    end

    :ok
  end

  @doc "The stored limits of a graph."
  @spec limits(String.t()) :: limits()
  def limits(name), do: :persistent_term.get(key(name), %{min_value: nil, max_value: nil})

  @doc "The event text for `value` against the graph's limits, or nil."
  @spec check(String.t(), number()) :: String.t() | nil
  def check(name, value) do
    %{min_value: min, max_value: max} = limits(name)

    cond do
      is_number(min) and value < min -> "Value #{show(value)} is below min_value #{min}"
      is_number(max) and value > max -> "Value #{show(value)} is above max_value #{max}"
      true -> nil
    end
  end

  # Angelweb took whole numbers, so a whole value reads "912", not "912.0".
  defp show(value) when is_float(value) do
    if value == Float.round(value),
      do: Integer.to_string(trunc(value)),
      else: Float.to_string(value)
  end

  defp show(value), do: to_string(value)

  defp key(name), do: {__MODULE__, name}
end
