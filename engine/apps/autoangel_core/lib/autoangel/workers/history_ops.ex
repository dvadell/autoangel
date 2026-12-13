defmodule Autoangel.Workers.HistoryOps do
  @moduledoc """
  The pure parts of what Workers do with stored history: planning a warm start
  and applying a seasonality decision to a Series (Requirements 44.1 to 44.5 and
  12.1 to 12.7). Reading history is `Autoangel.History`; this module never reads.
  """

  alias Autoangel.Detect.Seasonality
  alias Autoangel.History
  alias Autoangel.Kernel.Scoring.Elixir, as: Scoring

  @hour_ms 3_600_000

  @doc """
  Combines Samples read from storage with the live Samples buffered while the
  Series was warming. Returns `{stored_only, buffer}`: the stored Samples whose
  timestamp is not in the buffer, oldest first, then the buffered Samples,
  oldest first. Applying `stored_only` and then `buffer` applies each distinct
  timestamp exactly once (Property 44). `stored` holds `{ts, value}`; `ts_fun`
  gives the timestamp of a buffered item.
  """
  @spec plan([{integer(), term()}], [term()], (term() -> integer())) ::
          {[{integer(), term()}], [term()]}
  def plan(stored, buffer, ts_fun) do
    buffered = MapSet.new(buffer, ts_fun)

    stored_only =
      stored
      |> Enum.reject(fn {ts, _value} -> MapSet.member?(buffered, ts) end)
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.sort_by(&elem(&1, 0))

    {stored_only, Enum.sort_by(buffer, ts_fun)}
  end

  @doc "The raw storage rows of one Series as `{ts_ms, value}`."
  @spec stored_samples([tuple()], binary()) :: [{integer(), number()}]
  def stored_samples(rows, series_id) do
    for {^series_id, ts, value} <- rows, do: {ts, value}
  end

  @doc """
  The seasonality analysis of the given Series (`%{series_id => key}`), run in a
  background Task: reads 1-hour aggregates for the last 4 weeks and decides per
  Series. `:since` (`%{key => ts_ms}`) gives a Series' last level shift: the
  hours before it are moved by the size of the shift, so the pattern keeps its
  shape and takes the new level. Returns
  `{:ok, %{key => :keep | :clear | {:install, period, cells, strength}}}`; a read
  failure is `{:error, reason}` and leaves every Baseline unchanged.
  """
  @spec analyse_seasonality(%{binary() => term()}, integer(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def analyse_seasonality(ids_to_keys, now_ms, opts) do
    {range, _} = History.defaults()
    threshold = Keyword.get(opts, :threshold, Seasonality.default_threshold())
    {since, opts} = Keyword.pop(opts, :since, %{})

    case History.read(Map.keys(ids_to_keys), now_ms - range, now_ms, [{:resolution, :hour} | opts]) do
      {:ok, rows} ->
        hourly = Seasonality.hourly_from_rows(rows)

        decisions =
          for {id, key} <- ids_to_keys, into: %{} do
            {key, decide(Map.get(hourly, id, []), Map.get(since, key), threshold)}
          end

        {:ok, decisions}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Runs `analyse_seasonality/3` once per group (`%{end_ms => [{series_id, key}]}`)
  and merges the decisions. The first read failure is returned as it is.
  """
  @spec analyse_groups(%{integer() => [{binary(), term()}]}, keyword()) ::
          {:ok, map()} | {:error, term()}
  def analyse_groups(groups, opts) do
    Enum.reduce_while(groups, {:ok, %{}}, fn {end_ms, pairs}, {:ok, acc} ->
      case analyse_seasonality(Map.new(pairs), end_ms, opts) do
        {:ok, decisions} -> {:cont, {:ok, Map.merge(acc, decisions)}}
        error -> {:halt, error}
      end
    end)
  end

  @doc """
  Applies a seasonality decision to a Series entry (`kernel_state` and `meta`).
  `:clear` falls back to the robust Baseline; an install sets the per-phase cells
  and records the period so learning ends after the configured number of cycles.
  A state that cannot be decoded is left as it is.
  """
  @spec apply_decision(
          map(),
          :keep | :clear | {:install, 3..168, list()} | {:install, 3..168, list(), float()}
        ) :: map()
  def apply_decision(entry, :keep), do: entry

  def apply_decision(entry, :clear) do
    case Seasonality.clear(entry.kernel_state) do
      {:ok, state} ->
        meta = entry.meta |> Map.put(:seasonal, nil) |> Map.put(:seasonal_strength, nil)
        %{entry | kernel_state: state, meta: meta}

      {:error, _} ->
        entry
    end
  end

  # The 4-tuple also carries the autocorrelation that made the period significant.
  def apply_decision(entry, {:install, period, cells, strength}) do
    entry = apply_decision(entry, {:install, period, cells})
    %{entry | meta: Map.put(entry.meta, :seasonal_strength, strength)}
  end

  def apply_decision(entry, {:install, period, cells}) do
    case Seasonality.install(entry.kernel_state, period, cells) do
      {:ok, state} ->
        type = Scoring.seasonal_type(period)
        %{entry | kernel_state: state, meta: %{entry.meta | seasonal: {type, period * @hour_ms}}}

      {:error, _} ->
        entry
    end
  end

  # The stored hours lag the live Samples. Until an hour after the last level
  # shift is stored, the kernel's own (already shifted) Baseline is kept.
  defp decide(hourly, shift_ts, threshold) do
    if is_integer(shift_ts) and
         not Enum.any?(hourly, fn {hour, _} -> hour * @hour_ms >= shift_ts end),
       do: :keep,
       else: hourly |> level_adjust(shift_ts, threshold) |> install_or_clear(threshold)
  end

  defp install_or_clear(hourly, threshold) do
    case Seasonality.classify(hourly, threshold: threshold) do
      {:ok, period, strength} -> {:install, period, Seasonality.cells(hourly, period), strength}
      :none -> :clear
    end
  end

  @doc """
  Moves the hours before the level shift at `ts` by the median gap between the
  hours after it and the old pattern. The hours after it are kept as they are,
  so the pattern keeps its shape and takes the new level. With no shift, or no
  pattern before it, the hours are returned unchanged.
  """
  @spec level_adjust([{integer(), number()}], integer() | nil, number()) ::
          [{integer(), number()}]
  def level_adjust(hourly, nil, _threshold), do: hourly

  def level_adjust(hourly, ts, threshold) do
    {old, new} = Enum.split_with(hourly, fn {hour, _} -> hour * @hour_ms < ts end)

    with [_ | _] <- new,
         {:install, period, cells} <- Seasonality.analyse(old, threshold: threshold) do
      delta =
        median(for {hour, value} <- new, do: value - Enum.at(cells, Integer.mod(hour, period)).med)

      Enum.map(old, fn {hour, value} -> {hour, value + delta} end) ++ new
    else
      _ -> hourly
    end
  end

  defp median(values) do
    sorted = Enum.sort(values)
    n = length(sorted)
    middle = div(n, 2)

    if rem(n, 2) == 1,
      do: Enum.at(sorted, middle),
      else: (Enum.at(sorted, middle - 1) + Enum.at(sorted, middle)) / 2
  end
end
