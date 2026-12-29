defmodule Console.GraphsTest do
  @moduledoc "`/graphs`, the Angelweb list: status icons, sparklines, filter."
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias Console.{Components, GraphStatus}
  alias Console.Test.{FakeData, FakeEngine}

  @endpoint Console.Endpoint

  defp row(series, spark, meta \\ nil),
    do: %{series: series, spark: spark, latest: List.last(spark), meta: meta}

  @ok %{
    id: "11111111-1111-1111-1111-111111111111",
    name: "example_metric",
    labels: %{},
    kind: "gauge",
    status: "healthy"
  }
  @bad %{
    id: "22222222-2222-2222-2222-222222222222",
    name: "queue_depth",
    labels: %{},
    kind: "gauge",
    status: "anomalous"
  }
  @silent %{
    id: "33333333-3333-3333-3333-333333333333",
    name: "backup_time",
    labels: %{},
    kind: "gauge",
    status: "silent"
  }

  describe "GraphStatus.status/1" do
    test "no value means no data, silent means no data" do
      assert GraphStatus.status(row(@ok, [])) == :no_data
      assert GraphStatus.status(row(@silent, [1.0])) == :no_data
    end

    test "an open anomaly is not ok" do
      assert GraphStatus.status(row(@bad, [1.0])) == :not_ok
    end

    test "a latest value outside min or max is not ok, on the limit is ok" do
      meta = %{min_value: 0.0, max_value: 5.0}
      assert GraphStatus.status(row(@ok, [3.0], meta)) == :ok
      assert GraphStatus.status(row(@ok, [5.0], meta)) == :ok
      assert GraphStatus.status(row(@ok, [5.1], meta)) == :not_ok
      assert GraphStatus.status(row(@ok, [-0.1], meta)) == :not_ok
    end

    test "a graph with no limits is ok" do
      assert GraphStatus.status(row(@ok, [99.0], %{min_value: nil, max_value: nil})) == :ok
      assert GraphStatus.status(row(@ok, [99.0])) == :ok
    end
  end

  describe "sparkline_points/3" do
    test "no values draw nothing" do
      assert Components.sparkline_points([], 100, 20) == ""
    end

    test "the lowest value sits at the bottom, the highest at the top" do
      assert Components.sparkline_points([0.0, 10.0], 100, 20) == "2.0,18.0 98.0,2.0"
    end

    test "a flat line and a single value do not divide by zero" do
      assert Components.sparkline_points([5.0, 5.0, 5.0], 100, 20) =~ "2.0,18.0"
      assert Components.sparkline_points([5.0], 100, 20) == "50.0,18.0"
    end
  end

  describe "the page" do
    setup do
      Application.put_env(:autoangel_console, :auth, [{:bearer, "tok"}])
      FakeEngine.put(ready: true, test_pid: self())

      FakeData.put(
        heartbeat: DateTime.utc_now(),
        graphs: [row(@ok, [1.0, 2.0, 3.0]), row(@bad, [1.0, 9.0]), row(@silent, [])]
      )

      {:ok, conn: Plug.Conn.put_req_header(build_conn(), "authorization", "Bearer tok")}
    end

    test "each graph shows its icon, name and sparkline, and links to its page", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/graphs")

      assert html =~ "example_metric"
      assert html =~ ~s(href="/series/#{@ok.id}")
      assert html =~ ~s(alt="OK")
      assert html =~ ~s(alt="Not OK")
      assert html =~ ~s(alt="No data")
      assert html =~ "<polyline"
    end

    test "the row shows the bare name, not the labels", %{conn: conn} do
      labeled = %{@ok | labels: %{"reporter" => "jr@mordor"}}
      FakeData.put(heartbeat: DateTime.utc_now(), graphs: [row(labeled, [1.0])])

      {:ok, view, _html} = live(conn, "/graphs")

      assert view |> element(".graph-row__name") |> render() =~ ~r/>\s*example_metric\s*</
    end

    test "the filter keeps the graphs that match", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/graphs")

      html = view |> form("#filter", %{"q" => "queue"}) |> render_change()

      assert html =~ "queue_depth"
      refute html =~ "example_metric"
    end

    test "a filter with no match says so", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/graphs")
      html = view |> form("#filter", %{"q" => "zzz"}) |> render_change()
      assert html =~ "No graphs match"
    end

    test "a database failure keeps the page up", %{conn: conn} do
      FakeData.put(fail: true, heartbeat: nil)
      {:ok, _view, html} = live(conn, "/graphs")
      assert html =~ "The database could not be read"
    end
  end
end
