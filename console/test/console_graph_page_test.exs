defmodule Console.GraphPageTest do
  @moduledoc "The Series page with Angelweb's extras (title, notes, events, edit, live) and `/graphs/:name`."
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias Console.Test.{FakeData, FakeEngine}

  @endpoint Console.Endpoint

  @series %{
    id: "11111111-1111-1111-1111-111111111111",
    name: "queue_depth",
    labels: %{},
    kind: "gauge",
    status: "healthy"
  }
  @twin %{
    id: "22222222-2222-2222-2222-222222222222",
    name: "queue_depth",
    labels: %{"reporter" => "b"},
    kind: "gauge",
    status: "healthy"
  }
  @chart %{
    tier: :raw,
    points: [
      %{ts: ~U[2026-12-18 11:00:00Z], value: 1.0},
      %{ts: ~U[2026-12-18 11:01:00Z], value: 2.0}
    ],
    bands: []
  }

  setup do
    Application.put_env(:autoangel_console, :auth, [{:bearer, "tok"}])
    FakeEngine.put(ready: true, test_pid: self())

    FakeData.put(
      series: [@series],
      heartbeat: DateTime.utc_now(),
      chart: @chart,
      graph_info: %{
        meta: %{
          title: "Queue depth",
          notes: "Check the broker first.",
          min_value: nil,
          max_value: 500.0
        },
        events: [%{text: "Value 912 is above max_value 500.0", ts: ~U[2026-12-18 12:00:00Z]}]
      }
    )

    {:ok, conn: Plug.Conn.put_req_header(build_conn(), "authorization", "Bearer tok")}
  end

  test "the page shows the graph's title, notes and events", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/series/#{@series.id}")

    assert html =~ "<h1>Queue depth</h1>"
    assert html =~ "Check the broker first."
    assert html =~ "Value 912 is above max_value 500.0"
    assert html =~ "2026-12-18 12:00:00 UTC"
  end

  test "the chart carries its data and the requested range, and loads Chart.js", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/series/#{@series.id}")

    [json] = Regex.run(~r/data-chart="([^"]*)"/, html, capture: :all_but_first)
    data = json |> unescape() |> JSON.decode!()

    assert data["value"] == [1.0, 2.0]
    assert is_integer(data["from"]) and is_integer(data["to"]) and data["to"] > data["from"]
    assert html =~ ~S(src="/assets/chartjs/chart.umd.min.js")
    assert html =~ ~S(src="/assets/chartjs/autoangel-chart.js")
  end

  test "the chart code is served without a login, and makes no outside request" do
    for file <- ~W(chart.umd.min.js autoangel-chart.js) do
      conn = get(build_conn(), "/assets/chartjs/#{file}")
      assert conn.status == 200
    end

    conn = get(build_conn(), "/assets/chartjs/autoangel-chart.js")
    refute conn.resp_body =~ ~r{https?://}
  end

  test "without graph data the heading is the Series label and the lists are empty", %{conn: conn} do
    FakeData.put(series: [@series], heartbeat: DateTime.utc_now(), chart: @chart)
    {:ok, _view, html} = live(conn, "/series/#{@series.id}")

    assert html =~ "<h1>queue_depth</h1>"
    assert html =~ "No events."
    refute html =~ ~S(id="notes")
  end

  test "saving the form sends the title and notes to the Engine and shows them", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/series/#{@series.id}")

    view |> element("#edit-toggle") |> render_click()

    html =
      view
      |> form("#graph-form", %{"title" => "  Broker queue ", "notes" => "New note"})
      |> render_submit()

    assert_received {:graph_update, "queue_depth",
                     %{"title" => "Broker queue", "notes" => "New note"}}

    assert html =~ "<h1>Broker queue</h1>"
    assert html =~ "New note"
    assert html =~ "Saved."
    refute html =~ ~S(id="graph-form")
  end

  test "a refresh before the database has the new title keeps the saved title", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/series/#{@series.id}")
    view |> element("#edit-toggle") |> render_click()
    view |> form("#graph-form", %{"title" => "Broker queue", "notes" => "n"}) |> render_submit()

    send(view.pid, :tick)

    assert render(view) =~ "<h1>Broker queue</h1>"
  end

  test "the buttons have a help popup and About this Series is a table", %{conn: conn} do
    FakeEngine.put(
      ready: true,
      test_pid: self(),
      detail_result: {:ok, %{"status" => "healthy", "warming" => false, "direction" => "both"}}
    )

    {:ok, view, html} = live(conn, "/series/#{@series.id}")

    assert html =~ ~S(id="feedback-help")
    assert html =~ "Stops alerts for this series"
    assert render(view) =~ ~S(<table id="series-detail")
    assert html =~ ~S(<table id="series-edges")
  end

  test "a refused save keeps the form and says why", %{conn: conn} do
    FakeEngine.put(
      ready: true,
      test_pid: self(),
      graph_update_result: {:error, "the Engine refused the title"}
    )

    {:ok, view, _html} = live(conn, "/series/#{@series.id}")

    view |> element("#edit-toggle") |> render_click()
    html = view |> form("#graph-form", %{"title" => "x", "notes" => ""}) |> render_submit()

    assert html =~ "Not saved: the Engine refused the title."
    assert html =~ ~S(id="graph-form")
  end

  test "live updates redraw the chart until paused", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/series/#{@series.id}")
    assert has_element?(view, "#chart")

    send(view.pid, :tick)
    assert render(view) =~ ~S(id="chart-1")

    view |> element("#play-toggle") |> render_click()
    assert render(view) =~ "play live"

    send(view.pid, :tick)
    assert render(view) =~ ~S(id="chart-1")
    refute render(view) =~ ~S(id="chart-2")
  end

  test "the fullscreen button is on the chart", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/series/#{@series.id}")
    assert has_element?(view, "#chart-wrap #fullscreen")
  end

  describe "/graphs/:name" do
    test "one Series with that name goes to its page", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: to}}} = live(conn, "/graphs/queue_depth")
      assert to == "/series/#{@series.id}"
    end

    test "several Series with that name are listed", %{conn: conn} do
      FakeData.put(series: [@series, @twin], heartbeat: DateTime.utc_now())
      {:ok, _view, html} = live(conn, "/graphs/queue_depth")

      assert html =~ ~s(href="/series/#{@series.id}")
      assert html =~ ~s(href="/series/#{@twin.id}")
    end

    test "only the exact name counts", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/graphs/queue")
      assert html =~ "No graph is named"
    end
  end

  defp unescape(text) do
    text
    |> String.replace("&quot;", ~S("))
    |> String.replace("&amp;", "&")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
  end
end
