defmodule Autoangel.Detect.Seasonality do
  @moduledoc """
  Seasonality detection and per-phase Baselines (Requirements 12.1 to 12.7).

  Input is a Series' 1-hour means `{hour_index, mean}` (`hour_index` is the Unix
  time in hours). A period in whole hours is significant when the
  autocorrelation of the hourly means at that lag reaches the threshold
  (default 0.3) and the history covers at least two cycles.

  The candidate periods are a day (24 hours), a week (168 hours) and the periods
  the `augurs` periodogram finds in the hourly means (`Autoangel.Native`,
  3 to 168 hours). The periodogram is off by a sample or two, so each period it
  finds is moved to the best lag within one hour of it. If the Rust library is
  not loaded, only the day and the week are tried.

  Of the significant periods, the shortest is used, unless a longer one has an
  autocorrelation clearly higher (by 0.1). A period of 48 hours on a daily
  pattern therefore loses to 24.

  A significant period installs one Baseline cell per phase, seeded from the
  hourly means: the median, the median absolute deviation and the count.
  `Autoangel.Kernel.Scoring.Elixir` then scores with the cell of the Sample's
  phase and reports `:seasonal_daily` or `:seasonal_weekly`. With no
  significant period the Series falls back to the robust Baseline.
  """

  alias Autoangel.Kernel.State

  @periods [24, 168]
  @min_period 3
  @max_period 168
  @default_threshold 0.3
  @weekly_margin 0.1

  @type period :: 3..168
  @type hourly :: [{integer(), number()}]
  @type cell :: %{med: float(), mad: float(), n: non_neg_integer()}

  @doc "The analysis periods in hours."
  @spec periods() :: [24 | 168, ...]
  def periods, do: @periods

  @doc "The default significance threshold."
  @spec default_threshold() :: float()
  def default_threshold, do: @default_threshold

  @doc "True for a usable significance threshold: a number above 0 and at most 1."
  @spec valid_threshold?(term()) :: boolean()
  def valid_threshold?(value), do: is_number(value) and value > 0 and value <= 1

  @doc """
  Autocorrelation of the hourly means at `lag` hours. Only hours that have a
  partner `lag` hours later contribute. Returns `nil` with fewer than two
  cycles of history (`lag * 2` hours between the first and last mean), or when
  the means do not vary.
  """
  @spec acf(hourly(), pos_integer()) :: float() | nil
  def acf(hourly, lag) do
    by_hour = Map.new(hourly)
    hours = Map.keys(by_hour)

    if hours != [] and Enum.max(hours) - Enum.min(hours) + 1 >= 2 * lag,
      do: lagged_correlation(by_hour, lag),
      else: nil
  end

  defp lagged_correlation(by_hour, lag) do
    mean = Enum.sum(Map.values(by_hour)) / map_size(by_hour)
    pairs = for {h, v} <- by_hour, partner = by_hour[h + lag], partner != nil, do: {v, partner}
    variance = Enum.sum(for {_h, v} <- by_hour, do: (v - mean) * (v - mean))

    if variance > 1.0e-12 and pairs != [], do: correlation(pairs, mean), else: nil
  end

  # Normalised by the variance of the paired hours, so a full-length series of a
  # pure periodic signal gives 1.0.
  defp correlation(pairs, mean) do
    covariance = Enum.sum(for {a, b} <- pairs, do: (a - mean) * (b - mean))

    scale =
      Enum.sum(for {a, b} <- pairs, do: ((a - mean) * (a - mean) + (b - mean) * (b - mean)) / 2)

    if scale <= 1.0e-12, do: nil, else: covariance / scale
  end

  @doc """
  The significant period, in hours, of the hourly means, or `:none`.
  """
  @spec classify(hourly(), keyword()) :: {:ok, period(), float()} | :none
  def classify(hourly, opts \\ []) do
    threshold = Keyword.get(opts, :threshold, @default_threshold)

    significant =
      for period <- candidates(hourly),
          value = acf(hourly, period),
          value != nil and value >= threshold,
          do: {period, value}

    case significant do
      [] -> :none
      [first | rest] -> pick(first, rest)
    end
  end

  # The shortest period, unless a longer one is clearly more regular.
  defp pick({period, value}, []), do: {:ok, period, value}

  defp pick({_, value} = best, [{_, other} = next | rest]),
    do: pick(if(other > value + @weekly_margin, do: next, else: best), rest)

  @doc "The periods to try, in hours, shortest first: a day, a week and the periodogram's."
  @spec candidates(hourly()) :: [period()]
  def candidates(hourly), do: Enum.uniq(Enum.sort(@periods ++ detected_periods(hourly)))

  # The periodogram's periods, each moved to the best lag within one hour of it.
  defp detected_periods(hourly) do
    hourly
    |> dense()
    |> nif_periods()
    |> Enum.flat_map(&best_near(hourly, &1))
  end

  defp best_near(hourly, period) do
    scored =
      for lag <- (period - 1)..(period + 1)//1,
          lag >= @min_period and lag <= @max_period,
          value = acf(hourly, lag),
          do: {value, lag}

    if scored == [], do: [], else: [scored |> Enum.max() |> elem(1)]
  end

  defp nif_periods([_, _, _, _, _, _, _, _ | _] = values), do: nif_periods_of(values)
  defp nif_periods(_values), do: []

  defp nif_periods_of(values) do
    Autoangel.Native.detect_periods(values)
  rescue
    ErlangError -> []
  end

  # One value per hour from the first to the last; a missing hour repeats the one before.
  defp dense([]), do: []

  defp dense(hourly) do
    by_hour = Map.new(hourly)
    {first, last} = by_hour |> Map.keys() |> Enum.min_max()

    {values, _} =
      Enum.map_reduce(first..last, by_hour[first] * 1.0, fn hour, previous ->
        value = Map.get(by_hour, hour, previous) * 1.0
        {value, value}
      end)

    values
  end

  @doc "The per-phase cells for `period`, seeded from the hourly means."
  @spec cells(hourly(), period()) :: [cell()]
  def cells(hourly, period) do
    by_phase = Enum.group_by(hourly, fn {hour, _} -> Integer.mod(hour, period) end, &elem(&1, 1))

    for phase <- 0..(period - 1) do
      case Map.get(by_phase, phase, []) do
        [] ->
          %{med: 0.0, mad: 0.0, n: 0}

        values ->
          med = median(values)
          %{med: med * 1.0, mad: median(Enum.map(values, &abs(&1 - med))) * 1.0, n: length(values)}
      end
    end
  end

  @doc """
  Analyses `hourly` and returns the install decision:
  `{:install, period, cells}` or `:clear` (no significant period).
  """
  @spec analyse(hourly(), keyword()) :: {:install, period(), [cell()]} | :clear
  def analyse(hourly, opts \\ []) do
    case classify(hourly, opts) do
      {:ok, period, _acf} -> {:install, period, cells(hourly, period)}
      :none -> :clear
    end
  end

  @doc "Installs the cells into an encoded kernel state."
  @spec install(binary(), period(), [cell()]) :: {:ok, binary()} | {:error, :bad_state}
  def install(state_bin, period, cells)
      when period in @min_period..@max_period and length(cells) == period do
    with {:ok, state} <- State.decode(state_bin) do
      {:ok, State.encode(%{state | seasonal: %{period: period, cells: cells}})}
    end
  end

  @doc "Removes the seasonal Baseline from an encoded kernel state (robust fallback)."
  def clear(state_bin) do
    with {:ok, state} <- State.decode(state_bin), do: {:ok, State.encode(%{state | seasonal: nil})}
  end

  @doc "The period of an encoded kernel state in hours, or `nil`."
  @spec period(binary()) :: period() | nil
  def period(state_bin) do
    case State.decode(state_bin) do
      {:ok, %{seasonal: %{period: period}}} -> period
      _ -> nil
    end
  end

  defp median(values) do
    sorted = Enum.sort(values)
    n = length(sorted)

    if rem(n, 2) == 1,
      do: Enum.at(sorted, div(n, 2)),
      else: (Enum.at(sorted, div(n, 2) - 1) + Enum.at(sorted, div(n, 2))) / 2
  end

  @doc "Hourly means `{hour_index, mean}` from 1-hour aggregate rows `{series_id, ts_ms, min, max, mean, count}`."
  @spec hourly_from_rows([tuple()]) :: %{binary() => hourly()}
  def hourly_from_rows(rows) do
    Enum.group_by(rows, &elem(&1, 0), fn {_id, ts, _min, _max, mean, _count} ->
      {Integer.floor_div(ts, 3_600_000), mean}
    end)
  end
end
