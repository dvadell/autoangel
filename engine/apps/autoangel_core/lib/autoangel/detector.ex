defmodule Autoangel.Detector do
  @moduledoc """
  Pluggable anomaly detectors.

  A detector is one module in `lib/autoangel/detector/` that declares
  `@behaviour Autoangel.Detector`. It is found at start-up with no list to edit:
  every compiled module of `:autoangel_core` that declares the behaviour is a
  detector, known by its `name/0`. Adding a detector is adding one file.

  The Engine uses one detector for every Series. `AUTOANGEL_DETECTOR` (or
  `[detector] name` in the configuration file) picks it by name; the default is
  `"robust"`. An unknown name stops the Engine at start-up.

  A detector owns its per-Series state: an opaque binary that the Engine stores
  in checkpoints and passes back on each call. `score/3` must be pure. The
  Engine's `Decision` layer turns the results into anomalies, so each result map
  has the keys `Autoangel.Kernel.Scoring.Elixir` returns (`:ts`, `:score`,
  `:observed`, `:center`, `:spread`, `:baseline`, `:level_shift`, ...).

  Seasonality is optional. A detector that exports `install_seasonal/3`,
  `clear_seasonal/1` and `seasonal_type/1` gets the daily, weekly or other
  period the Engine finds in stored history. Without them, the Engine leaves
  its state alone.

  Checkpoints written by one detector are not read by another: after a switch,
  `state_kind/1` refuses the old state and each Series starts learning again.
  """

  alias Autoangel.Kernel.Params

  @default "robust"

  @type kind :: :gauge | :counter
  @type sample :: {integer(), number() | :nan | :inf | :neg_inf, kind()}

  @doc "The name `AUTOANGEL_DETECTOR` uses to pick this detector."
  @callback name() :: String.t()

  @doc "A fresh, encoded state for a new Series of `kind`."
  @callback new_state(kind()) :: binary()

  @doc "The kind stored in an encoded state, or an error for a state it cannot read."
  @callback state_kind(binary()) :: {:ok, kind()} | {:error, term()}

  @doc "Scores Samples in order. Returns the new state and one result per Sample."
  @callback score(binary(), [sample()], Params.t()) :: {:ok, binary(), [map()]} | {:error, term()}

  @doc "The latest Sample the state holds, as `{ts_ms, value}`."
  @callback latest(binary()) :: {integer(), number()} | nil

  @doc "Installs a seasonal Baseline: `period` hours, one cell per phase."
  @callback install_seasonal(binary(), pos_integer(), list()) :: {:ok, binary()} | {:error, term()}

  @doc "Removes the seasonal Baseline."
  @callback clear_seasonal(binary()) :: {:ok, binary()} | {:error, term()}

  @doc "The baseline type reported for a period, such as `:seasonal_daily`."
  @callback seasonal_type(pos_integer()) :: atom()

  @optional_callbacks latest: 1, install_seasonal: 3, clear_seasonal: 1, seasonal_type: 1

  @doc "The default detector name."
  @spec default() :: String.t()
  def default, do: @default

  @doc "Every detector compiled into the Engine, as `%{name => module}`."
  @spec all() :: %{String.t() => module()}
  def all do
    modules =
      case Application.spec(:autoangel_core, :modules) do
        list when is_list(list) -> list
        _ -> []
      end

    for module <- modules, detector?(module), into: %{}, do: {module.name(), module}
  end

  @doc "Whether `name` is a known detector."
  @spec known?(term()) :: boolean()
  def known?(name) when is_binary(name), do: Map.has_key?(all(), name)
  def known?(_), do: false

  @doc "Makes the detector called `name` the one the Engine uses."
  @spec select(String.t()) :: {:ok, module()} | {:error, :unknown_detector}
  def select(name) do
    case Map.fetch(all(), name) do
      {:ok, module} ->
        :persistent_term.put({__MODULE__, :current}, module)
        {:ok, module}

      :error ->
        {:error, :unknown_detector}
    end
  end

  @doc "The detector in use. Before `select/1` runs, the default."
  @spec current() :: module()
  def current do
    :persistent_term.get({__MODULE__, :current}, Autoangel.Detector.Robust)
  end

  @doc "The name of the detector in use."
  @spec current_name() :: String.t()
  def current_name, do: current().name()

  # Calls on the detector in use.

  @doc "A fresh state from the detector in use."
  @spec new_state(kind()) :: binary()
  def new_state(kind), do: current().new_state(kind)

  @doc "The kind stored in a state, read by the detector in use."
  @spec state_kind(binary()) :: {:ok, kind()} | {:error, term()}
  def state_kind(state), do: current().state_kind(state)

  @doc "Scores Samples with the detector in use."
  @spec score(binary(), [sample()], Params.t()) :: {:ok, binary(), [map()]} | {:error, term()}
  def score(state, samples, params), do: current().score(state, samples, params)

  @doc "The latest Sample in a state, or nil when the detector does not say."
  @spec latest(binary()) :: {integer(), number()} | nil
  def latest(state), do: optional(:latest, [state], nil)

  @doc "Installs a seasonal Baseline, or `{:error, :unsupported}`."
  @spec install_seasonal(binary(), pos_integer(), list()) :: {:ok, binary()} | {:error, term()}
  def install_seasonal(state, period, cells),
    do: optional(:install_seasonal, [state, period, cells], {:error, :unsupported})

  @doc "Removes the seasonal Baseline, or `{:error, :unsupported}`."
  @spec clear_seasonal(binary()) :: {:ok, binary()} | {:error, term()}
  def clear_seasonal(state), do: optional(:clear_seasonal, [state], {:error, :unsupported})

  @doc "The baseline type for a period."
  @spec seasonal_type(pos_integer()) :: atom()
  def seasonal_type(period), do: optional(:seasonal_type, [period], :seasonal_period)

  defp optional(fun, args, fallback) do
    module = current()

    if function_exported?(module, fun, length(args)),
      do: apply(module, fun, args),
      else: fallback
  end

  defp detector?(module) do
    Code.ensure_loaded?(module) and __MODULE__ in behaviours(module)
  end

  defp behaviours(module) do
    module.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()
  end
end
