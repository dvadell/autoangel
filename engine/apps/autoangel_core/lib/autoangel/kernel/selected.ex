defmodule Autoangel.Kernel.Selected do
  @moduledoc """
  The scoring entry point the Workers use. It calls the detector chosen at
  start-up (`Autoangel.Detector`, `AUTOANGEL_DETECTOR`, default `"robust"`).
  """

  @type implementation :: :elixir

  @doc "The language of the scoring kernel. Every detector today is Elixir."
  @spec implementation() :: implementation()
  def implementation, do: :elixir

  @doc "Scores Samples with the detector in use."
  def score(state, samples, params \\ %Autoangel.Kernel.Params{}),
    do: Autoangel.Detector.score(state, samples, params)
end
