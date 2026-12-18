defmodule Console.Test.FakeData do
  @moduledoc """
  In-memory `Console.Data`. A test stores its fixtures with `put/1`; setting
  `:fail` to true makes every call answer `{:error, :database}`. State lives in
  the application env, so it is shared with the LiveView processes under test.
  """
  @behaviour Console.Data

  def put(fixtures), do: Application.put_env(:autoangel_console, __MODULE__, Map.new(fixtures))

  defp get(key, default),
    do: Map.get(Application.get_env(:autoangel_console, __MODULE__, %{}), key, default)

  defp answer(fun), do: if(get(:fail, false), do: {:error, :database}, else: {:ok, fun.()})

  @impl true
  def list_anomalies(now, recent),
    do: answer(fn -> Console.AnomalyList.select(get(:anomalies, []), now, recent) end)

  @impl true
  def candidates(ids),
    do:
      answer(fn ->
        get(:candidates, [])
        |> Enum.filter(&(&1.anomaly_id in ids))
        |> Enum.group_by(& &1.anomaly_id)
      end)

  @impl true
  def list_series(term),
    do: answer(fn -> Enum.filter(get(:series, []), &Console.SeriesSearch.matches?(&1, term)) end)

  @impl true
  def series(ids), do: answer(fn -> Enum.filter(get(:series, []), &(&1.id in ids)) end)

  @impl true
  def anomaly(id), do: answer(fn -> Enum.find(get(:anomalies, []), &(&1.id == id)) end)

  @impl true
  def chart(_series, from, to, now, _opts \\ []) do
    answer(fn ->
      chart = get(:chart, %{tier: :raw, points: [], bands: []})
      Map.put(chart, :markers, Console.Chart.markers(get(:anomalies, []), from, to, now))
    end)
  end

  @impl true
  def latest_heartbeat, do: answer(fn -> get(:heartbeat, nil) end)

  @impl true
  def sample_edges(_series), do: answer(fn -> get(:edges, %{first: nil, last: nil}) end)

  @impl true
  def graphs(term),
    do:
      answer(fn ->
        get(:graphs, [])
        |> Enum.filter(&Console.SeriesSearch.matches?(&1.series, term))
      end)

  @impl true
  def graph_info(name, limit),
    do:
      answer(fn ->
        info = get(:graph_info, %{})

        %{meta: info[:meta], events: info |> Map.get(:events, []) |> Enum.take(limit)}
        |> Map.put(:name, name)
      end)
end

defmodule Console.Test.FakeEngine do
  @moduledoc "A fake Control_API client that records each feedback request it receives."
  @behaviour Console.EngineClient

  def put(opts), do: Application.put_env(:autoangel_console, __MODULE__, Map.new(opts))

  defp get(key, default),
    do: Map.get(Application.get_env(:autoangel_console, __MODULE__, %{}), key, default)

  @impl true
  def ready?, do: get(:ready, true)

  @impl true
  def feedback(action, target) do
    if pid = get(:test_pid, nil), do: send(pid, {:feedback, action, target})
    get(:feedback_result, :ok)
  end

  @impl true
  def evaluate(target, value, timestamp) do
    if pid = get(:test_pid, nil), do: send(pid, {:evaluate, target, value, timestamp})
    get(:evaluate_result, {:error, "not set"})
  end

  @impl true
  def graph_update(name, fields) do
    if pid = get(:test_pid, nil), do: send(pid, {:graph_update, name, fields})
    get(:graph_update_result, :ok)
  end

  @impl true
  def detail(_target), do: get(:detail_result, {:error, "the Engine does not hold this Series yet"})
end
