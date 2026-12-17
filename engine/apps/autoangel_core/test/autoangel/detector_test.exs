defmodule Autoangel.DetectorTest do
  use ExUnit.Case, async: false

  alias Autoangel.Config
  alias Autoangel.Detector
  alias Autoangel.Kernel.Params
  alias Autoangel.Kernel.Scoring

  setup do
    on_exit(fn -> Detector.select(Detector.default()) end)
  end

  test "finds the robust detector with no list to edit" do
    assert Detector.all()["robust"] == Detector.Robust
    assert Detector.known?("robust")
    refute Detector.known?("no-such-detector")
    refute Detector.known?(nil)
  end

  test "robust is the default and is used before any selection" do
    assert Detector.default() == "robust"
    assert Detector.current() == Detector.Robust
  end

  test "select/1 picks a known detector and refuses an unknown one" do
    assert {:ok, Detector.Robust} = Detector.select("robust")
    assert Detector.current_name() == "robust"
    assert {:error, :unknown_detector} = Detector.select("no-such-detector")
    assert Detector.current() == Detector.Robust
  end

  test "the robust detector scores exactly like the reference kernel" do
    state = Detector.new_state(:gauge)
    samples = for i <- 1..50, do: {i * 60_000, 10.0 + rem(i, 3), :gauge}

    assert Detector.score(state, samples, %Params{}) ==
             Scoring.Elixir.score(state, samples, %Params{})

    assert {:ok, :gauge} = Detector.state_kind(state)
    assert {:error, _} = Detector.state_kind("not a state")
  end

  test "latest/1 and seasonality calls go through the detector" do
    {:ok, state, _} = Detector.score(Detector.new_state(:gauge), [{60_000, 4.0, :gauge}], %Params{})
    assert Detector.latest(state) == {60_000, 4.0}

    cells = for _ <- 1..24, do: %{med: 1.0, mad: 0.1, n: 5}
    assert {:ok, seasonal} = Detector.install_seasonal(state, 24, cells)
    assert {:ok, _plain} = Detector.clear_seasonal(seasonal)
    assert Detector.seasonal_type(24) == :seasonal_daily
    assert Detector.seasonal_type(12) == :seasonal_period
  end

  test "AUTOANGEL_DETECTOR picks the detector; an unknown name is refused" do
    assert {:ok, config} = Config.load("\n", %{})
    assert config.detector.name == "robust"

    assert {:ok, config} = Config.load("\n", %{"AUTOANGEL_DETECTOR" => "robust"})
    assert config.detector.name == "robust"

    assert catch_exit(Config.load("\n", %{"AUTOANGEL_DETECTOR" => "no-such-detector"})) ==
             {:shutdown, {:invalid_configuration, [:detector]}}
  end
end
