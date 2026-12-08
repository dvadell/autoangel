defmodule Autoangel.SeriesInspectTest do
  @moduledoc "Read-only Series inspection: test-value evaluation and Series detail."
  use ExUnit.Case, async: true

  alias Autoangel.Detect.Decision.Meta
  alias Autoangel.Kernel.{Params, Scoring, State}
  alias Autoangel.SeriesInspect
  alias Autoangel.Workers.Worker

  @minute 60_000
  @start 1_700_000_000_000

  # A cos(x) Series between -1 and 1, one Sample a minute.
  defp cos_entry(status \\ :healthy) do
    samples = for i <- 0..299, do: {@start + i * @minute, :math.cos(i / 10), :gauge}

    {:ok, state, _} =
      Scoring.Elixir.score(State.encode(State.new(kind: :gauge)), samples, %Params{})

    latest = @start + 299 * @minute

    %{
      key: {"wave", [{"job", "test"}]},
      kind: :gauge,
      kernel_state: state,
      meta: %Meta{
        key: {"wave", [{"job", "test"}]},
        kind: :gauge,
        status: status,
        first_ts: @start,
        latest_ts: latest,
        typical_interval_ms: @minute
      }
    }
  end

  describe "evaluate/5" do
    test "a value inside the wave is normal and one far outside is anomalous" do
      entry = cos_entry()
      ts = @start + 300 * @minute

      assert {:ok, normal} = SeriesInspect.evaluate(entry, ts, 0.3, %Params{}, %{})
      assert normal["scored"]
      refute normal["anomalous"]
      assert normal["lower"] < 0.3 and 0.3 < normal["upper"]

      # The robust range is about 6 scaled MADs around the median, so for a wave
      # between -1 and 1 it reaches about +-6: 2 is unusual but not anomalous.
      assert {:ok, two} = SeriesInspect.evaluate(entry, ts, 2.0, %Params{}, %{})
      refute two["anomalous"]

      assert {:ok, high} = SeriesInspect.evaluate(entry, ts, 10.0, %Params{}, %{})
      assert high["anomalous"]
      assert high["score"] >= high["threshold"]
      assert high["upper"] < 10.0
      assert high["baseline"] == "robust"
      refute high["learning"]
    end

    test "the learning flag is reported" do
      {:ok, result} =
        SeriesInspect.evaluate(cos_entry(:learning), @start + 300 * @minute, 2.0, %Params{}, %{})

      assert result["learning"]
    end

    test "a counter value at or before the latest Sample cannot be scored" do
      samples = for i <- 0..50, do: {@start + i * @minute, i * 10.0, :counter}

      {:ok, state, _} =
        Scoring.Elixir.score(State.encode(State.new(kind: :counter)), samples, %Params{})

      entry = %{cos_entry() | kind: :counter, kernel_state: state}

      assert {:ok, %{"scored" => false, "anomalous" => false, "note" => note}} =
               SeriesInspect.evaluate(entry, @start, 1.0, %Params{}, %{})

      assert note =~ "rate"
    end
  end

  describe "detail/2" do
    test "describes the Series" do
      detail = SeriesInspect.detail(cos_entry(:learning), %{learning: %{duration: 3600}})

      assert detail["kind"] == "gauge"
      assert detail["status"] == "learning"
      assert detail["first_ts"] == @start
      assert detail["latest_ts"] == @start + 299 * @minute
      assert_in_delta detail["latest_value"], :math.cos(29.9), 1.0e-9
      assert detail["learning_ends_at"] == @start + 3_600_000
      assert detail["seasonality"] == nil
      assert detail["direction"] == "both"
    end

    test "reports a seasonal period and its strength" do
      entry = cos_entry()
      meta = %{entry.meta | seasonal: {:seasonal_weekly, 168 * 3_600_000}, seasonal_strength: 0.9}

      assert SeriesInspect.detail(%{entry | meta: meta}, %{})["seasonality"] == %{
               "period" => "weekly",
               "period_hours" => 168,
               "strength" => 0.9
             }
    end
  end

  test "a Worker answers both without changing its state" do
    index = System.unique_integer([:positive])

    {:ok, pid} =
      Worker.start_link(
        index: index,
        name: nil,
        queue_counter: :atomics.new(1, signed: true),
        dispatcher: nil,
        correlator: nil,
        sweep_timer: false
      )

    on_exit(fn ->
      :persistent_term.erase({Worker, index})
      :persistent_term.erase({Worker, :capacity, index})
    end)

    entry = cos_entry()
    :ok = Worker.put_series(pid, entry.key, entry.kernel_state, entry.meta)
    before = :sys.get_state(pid)

    assert {:ok, %{"anomalous" => true}} =
             Worker.evaluate(pid, entry.key, @start + 300 * @minute, 10.0)

    assert {:ok, %{"status" => "healthy"}} = Worker.detail(pid, entry.key)
    assert :sys.get_state(pid) == before

    assert {:error, :not_found} = Worker.evaluate(pid, {"other", []}, nil, 1.0)
    assert {:error, :not_found} = Worker.detail(pid, {"other", []})
  end
end
