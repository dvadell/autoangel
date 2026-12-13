defmodule Autoangel.SeriesInspect do
  @moduledoc """
  Read-only views of one Series a Worker holds, for the Control_API:

    * `evaluate/5` scores a test value against the Series' current Baseline and
      says how it would be judged. The kernel is pure, so the Series' state is
      not changed and nothing is stored.
    * `detail/2` describes the Series: status, first and latest Sample times,
      the latest value, seasonality, the last level shift and the settings that
      change how values are judged.

  Both return JSON-ready maps with string keys.
  """

  alias Autoangel.Detect.Decision
  alias Autoangel.Kernel
  alias Autoangel.Kernel.State

  @doc """
  Scores `value` at `ts` (ms) on a copy of `entry`'s kernel state. Returns
  `{:ok, map}` or `{:error, reason}` when the kernel refuses the Sample.
  """
  @spec evaluate(map(), integer(), number(), map(), Decision.config()) ::
          {:ok, map()} | {:error, term()}
  def evaluate(entry, ts, value, params, cfg) do
    case Kernel.Selected.score(entry.kernel_state, [{ts, value, entry.kind}], params) do
      {:ok, _state, [result]} -> {:ok, verdict(entry, ts, value, result, cfg)}
      {:ok, _state, _other} -> {:error, :no_result}
      {:error, reason} -> {:error, reason}
    end
  end

  defp verdict(entry, ts, value, %{score: nil}, _cfg) do
    %{
      "timestamp" => ts,
      "value" => value,
      "scored" => false,
      "anomalous" => false,
      "learning" => entry.meta.status == :learning,
      "note" => unscored_note(entry)
    }
  end

  defp verdict(entry, ts, value, result, cfg) do
    %{threshold: threshold, anomalous?: anomalous?} = Decision.verdict(entry.meta, result, cfg)

    %{
      "timestamp" => ts,
      "value" => value,
      "scored" => true,
      "observed" => result.observed,
      "score" => result.score,
      "threshold" => threshold,
      "anomalous" => anomalous?,
      "lower" => result.lower,
      "upper" => result.upper,
      "baseline" => to_string(result.baseline_type),
      "learning" => entry.meta.status == :learning
    }
  end

  defp unscored_note(%{kind: :counter}),
    do: "a counter is scored by its rate, which needs a time after the latest Sample"

  defp unscored_note(_entry), do: "the value could not be scored"

  @doc "Describes `entry`; see the module documentation."
  @spec detail(map(), Decision.config()) :: map()
  def detail(entry, cfg) do
    meta = entry.meta
    {latest_ts, latest_value} = latest(entry)

    %{
      "kind" => to_string(entry.kind),
      "status" => to_string(meta.status),
      "warming" => Map.get(meta, :warming?, false) == true,
      "first_ts" => meta.first_ts,
      "latest_ts" => meta.latest_ts || latest_ts,
      "latest_value" => latest_value,
      "typical_interval_ms" => meta.typical_interval_ms,
      "learning_ends_at" => Decision.learning_ends_at(meta, cfg),
      "seasonality" => seasonality(meta),
      "last_level_shift_ts" => Map.get(meta, :shift_ts),
      "direction" => to_string(meta.direction_override || meta.direction || :both),
      "sensitivity" => meta.sensitivity_override,
      "open_anomaly_since" => open_since(meta)
    }
  end

  defp latest(entry) do
    case State.decode(entry.kernel_state) do
      {:ok, %{prev: {ts, value}}} -> {ts, value}
      _ -> {nil, nil}
    end
  end

  defp seasonality(%{seasonal: {type, period_ms}} = meta) do
    %{
      "period" => period_name(type),
      "period_hours" => div(period_ms, 3_600_000),
      "strength" => Map.get(meta, :seasonal_strength)
    }
  end

  defp seasonality(_meta), do: nil

  defp period_name(:seasonal_weekly), do: "weekly"
  defp period_name(:seasonal_daily), do: "daily"
  defp period_name(_other), do: "other"

  defp open_since(%{open_value_anomaly: %{start_ms: start}}), do: start
  defp open_since(_meta), do: nil
end
