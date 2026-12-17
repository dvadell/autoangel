defmodule Autoangel.Detector.Robust do
  @moduledoc """
  The default detector, `"robust"`.

  A robust rolling z-score: the median and spread of the last values, or of the
  Sample's hour cell when a daily, weekly or other period is installed, a 0-100
  score, and CUSUM level shifts. The scoring is
  `Autoangel.Kernel.Scoring.Elixir`; the seasonal cells are set by
  `Autoangel.Detect.Seasonality`. The state is `Autoangel.Kernel.State`.
  """

  @behaviour Autoangel.Detector

  alias Autoangel.Detect.Seasonality
  alias Autoangel.Kernel.Scoring
  alias Autoangel.Kernel.State

  @impl true
  def name, do: "robust"

  @impl true
  def new_state(kind), do: State.encode(State.new(kind: kind))

  @impl true
  def state_kind(state_bin) do
    case State.decode(state_bin) do
      {:ok, state} -> {:ok, state.kind}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def score(state_bin, samples, params), do: Scoring.Elixir.score(state_bin, samples, params)

  @impl true
  def latest(state_bin) do
    case State.decode(state_bin) do
      {:ok, %{prev: {ts, value}}} -> {ts, value}
      _ -> nil
    end
  end

  @impl true
  def install_seasonal(state_bin, period, cells), do: Seasonality.install(state_bin, period, cells)

  @impl true
  def clear_seasonal(state_bin), do: Seasonality.clear(state_bin)

  @impl true
  def seasonal_type(period), do: Scoring.Elixir.seasonal_type(period)
end
