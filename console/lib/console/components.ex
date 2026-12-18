defmodule Console.Layouts do
  @moduledoc "Root HTML layout. LiveView JavaScript is served from the phoenix deps, no build step."
  use Phoenix.Component

  def root(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="csrf-token" content={Phoenix.Controller.get_csrf_token()} />
        <title>Autoangel Console</title>
        <link rel="stylesheet" href="/assets/angel/graphs.css" />
        <link rel="stylesheet" href="/assets/angel/console.css" />
        <link rel="stylesheet" href="/assets/uplot/uPlot.min.css" />
        <script defer src="/assets/uplot/uPlot.iife.min.js"></script>
        <script defer src="/assets/phoenix/phoenix.min.js"></script>
        <script defer src="/assets/live/phoenix_live_view.min.js"></script>
        <script>
          // Interactive chart: uPlot draws the line, the normal band and the Anomaly
          // spans. Hover shows the exact time and value. Drag to zoom, double-click to reset.
          window.AutoangelChart = {
            mounted() { this.draw(); },
            updated() { this.draw(); },
            destroyed() { if (this.plot) this.plot.destroy(); },
            draw() {
              if (typeof uPlot === "undefined") return; // keep the static SVG
              const d = JSON.parse(this.el.dataset.chart);
              if (this.plot) this.plot.destroy();
              this.el.innerHTML = "";
              const fmt = (v) => v == null ? "-" : (Math.abs(v) >= 1000 ? v.toFixed(1) : +v.toPrecision(5)).toString();
              const ts = d.ts.map((t) => t / 1000);
              const opts = {
                width: Math.max(this.el.clientWidth, 300), height: 320,
                cursor: {drag: {x: true, y: false}, points: {size: 10, width: 2}},
                scales: {x: {time: true}},
                legend: {live: true},
                axes: [{}, {values: (u, vs) => vs.map(fmt), size: 70}],
                series: [
                  {label: "Time (UTC)", value: (u, v) => v == null ? "-" :
                     new Date(v * 1000).toISOString().replace("T", " ").slice(0, 19)},
                  {label: "Value", stroke: "#0b4c3f", width: 1.5, value: (u, v) => fmt(v),
                   points: {show: d.ts.length < 400, size: 5}},
                  {label: "Normal low", stroke: "#60815b", dash: [4, 4], width: 1, value: (u, v) => fmt(v)},
                  {label: "Normal high", stroke: "#60815b", dash: [4, 4], width: 1, value: (u, v) => fmt(v)},
                ],
                bands: [{series: [3, 2], fill: "rgba(50,165,55,0.18)"}],
                hooks: {
                ready: [(u) => u.over.appendChild(tip)],
                setCursor: [(u) => {
                  const idx = u.cursor.idx, left = u.cursor.left;
                  if (idx == null || left == null || left < 0) { tip.style.display = "none"; return; }
                  const t = u.data[0][idx] * 1000;
                  const anomaly = d.spans.some(([a, b]) => t >= a && t <= b);
                  const lo = u.data[2][idx], hi = u.data[3][idx];
                  tip.innerHTML = "<b>" + new Date(t).toISOString().replace("T", " ").slice(0, 19) + " UTC</b><br>" +
                    "Value: <b>" + fmt(u.data[1][idx]) + "</b><br>" +
                    (lo == null ? "Normal range: none yet" : "Normal range: " + fmt(lo) + " to " + fmt(hi)) +
                    (anomaly ? "<br><span style='color:#a1281f'><b>Inside an anomaly</b></span>" : "");
                  tip.style.display = "block";
                  const flip = left > u.over.clientWidth / 2;
                  tip.style.left = (flip ? left - tip.offsetWidth - 14 : left + 14) + "px";
                  tip.style.top = Math.max(u.cursor.top - tip.offsetHeight - 8, 0) + "px";
                }],
                draw: [(u) => {
                  const ctx = u.ctx, r = uPlot.pxRatio;
                  ctx.save(); ctx.font = (12 * r) + "px system-ui, sans-serif";
                  ctx.fillStyle = "#a1281f";
                  for (const [a, b] of d.spans) {
                    const x1 = Math.max(u.valToPos(a / 1000, "x", true), u.bbox.left);
                    const x2 = Math.min(u.valToPos(b / 1000, "x", true), u.bbox.left + u.bbox.width);
                    if (x2 > x1) ctx.fillText("Anomaly", x1 + 3 * r, u.bbox.top + 14 * r);
                  }
                  const i = d.upper.findIndex((v) => v != null);
                  if (i >= 0) {
                    ctx.fillStyle = "#0b4c3f";
                    ctx.fillText("Normal range", u.valToPos(u.data[0][i], "x", true) + 3 * r,
                      u.valToPos(d.upper[i], "y", true) - 4 * r);
                  }
                  ctx.restore();
                }],
                drawClear: [(u) => {
                  const ctx = u.ctx; ctx.save(); ctx.fillStyle = "rgba(220,60,50,0.18)";
                  for (const [a, b] of d.spans) {
                    const x1 = Math.max(u.valToPos(a / 1000, "x", true), u.bbox.left);
                    const x2 = Math.min(u.valToPos(b / 1000, "x", true), u.bbox.left + u.bbox.width);
                    if (x2 > x1) ctx.fillRect(x1, u.bbox.top, Math.max(x2 - x1, 2), u.bbox.height);
                  }
                  ctx.restore();
                }]},
              };
              const tip = document.createElement("div");
              tip.style.cssText = "position:absolute;display:none;pointer-events:none;z-index:10;" +
                "background:#fff;border:1px solid #888;padding:4px 8px;font:12px system-ui,sans-serif;" +
                "box-shadow:0 1px 4px rgba(0,0,0,.3);white-space:nowrap";
              this.plot = new uPlot(opts, [ts, d.value, d.lower, d.upper], this.el);
              if (!this.resizer) {
                this.resizer = new ResizeObserver(() => this.plot && this.plot.setSize({width: Math.max(this.el.clientWidth, 300), height: 320}));
                this.resizer.observe(this.el);
              }
            },
          };
        </script>
        <script>
          window.addEventListener("DOMContentLoaded", () => {
            const token = document.querySelector("meta[name='csrf-token']").getAttribute("content");
            const hooks = {Chart: window.AutoangelChart};
            const socket = new LiveView.LiveSocket("/live", Phoenix.Socket, {params: {_csrf_token: token}, hooks});
            socket.connect();
          });
        </script>
      </head>
      <body class="graphs-page">
        {@inner_content}
      </body>
    </html>
    """
  end
end

defmodule Console.Components do
  @moduledoc "Shared view pieces: page frame with the Engine banner, chart, feedback buttons, formatting."
  use Phoenix.Component

  attr(:status, :map, required: true)
  slot(:inner_block, required: true)

  def page(assigns) do
    ~H"""
    <div class="graphs-page__body">
      <aside class="sidebar">
        <div class="sidebar__top">
          <a href="/" class="sidebar__brand">
            <span class="sidebar__badge" aria-hidden="true">A</span>
            <span class="sidebar__brand-name">Autoangel</span>
          </a>
          <nav class="sidebar__nav" aria-label="Main">
            <a href="/graphs" class="nav-item">
              <span class="nav-item__icon">
                <img src="/assets/angel/images/icon-home.svg" width="24" height="22" alt="" />
              </span>
              <span class="nav-item__label">Graphs</span>
            </a>
            <a href="/series" class="nav-item">
              <span class="nav-item__icon"></span>
              <span class="nav-item__label">Series</span>
            </a>
            <a href="/" class="nav-item">
              <span class="nav-item__icon">
                <img src="/assets/angel/images/icon-last-events.svg" width="24" height="24" alt="" />
              </span>
              <span class="nav-item__label nav-item__label--lg">Anomalies</span>
            </a>
          </nav>
        </div>
      </aside>
      <main class="graphs-page__main">
        <div :if={@status.not_reporting} class="banner" role="status" id="engine-banner">
          Engine not reporting.
          <span :if={@status.heartbeat}>Last Heartbeat: {format_time(@status.heartbeat)}.</span>
          <span :if={!@status.heartbeat}>No Heartbeat recorded.</span>
          Stored data is still shown.
        </div>
        <section class="graphs-card console-card">
          {render_slot(@inner_block)}
        </section>
      </main>
    </div>
    """
  end

  attr(:status, :map, required: true)
  attr(:result, :any, default: nil)

  def feedback_buttons(assigns) do
    ~H"""
    <div class="feedback" id="feedback">
      <button
        type="button"
        phx-click="feedback"
        phx-value-action="mute"
        phx-disable-with="Sending…"
        disabled={!@status.engine_ready}
      >
        mute
      </button>
      <button
        type="button"
        phx-click="feedback"
        phx-value-action="this is normal"
        phx-disable-with="Sending…"
        disabled={!@status.engine_ready}
      >
        this is normal
      </button>
      <span :if={!@status.engine_ready}>Feedback is unavailable: the Engine is not ready.</span>
      <p :if={match?({:ok, _}, @result)} class="notice" role="status">
        Applied: {elem(@result, 1)}.
      </p>
      <p :if={match?({:error, _}, @result)} class="error" role="alert">
        Not applied: {elem(@result, 1)}.
      </p>
    </div>
    """
  end

  attr(:chart, :map, required: true)
  attr(:from, :any, required: true)
  attr(:to, :any, required: true)
  attr(:label, :string, required: true)
  attr(:version, :integer, default: 0)

  @width 800
  @height 240

  def chart(assigns) do
    assigns =
      assigns
      |> assign(:geometry, geometry(assigns.chart, assigns.from, assigns.to))
      |> assign(:data, chart_json(assigns.chart, assigns.to))

    ~H"""
    <div id="chart-wrap">
    <button type="button" id="fullscreen" onclick="document.getElementById('chart-wrap').requestFullscreen && document.getElementById('chart-wrap').requestFullscreen()">
      fullscreen
    </button>
    <div
      id={if @version == 0, do: "chart", else: "chart-#{@version}"}
      phx-hook="Chart"
      phx-update="ignore"
      data-tier={@chart.tier}
      data-chart={@data}
    >
    <svg
      viewBox={"0 0 #{@geometry.width} #{@geometry.height}"}
      role="img"
      aria-label={"#{@label}: #{length(@chart.points)} points, #{@chart.tier} tier, #{length(@chart.markers)} anomalies"}
    >
      <rect
        :for={m <- @geometry.markers}
        x={m.x}
        y="0"
        width={m.w}
        height={@geometry.height}
        fill="#f6c3c0"
        class="marker"
      />
      <polygon :if={@geometry.band != ""} points={@geometry.band} fill="#cfe3f7" class="band" />
      <polyline points={@geometry.line} fill="none" stroke="#0b4c3f" stroke-width="1.5" />
    </svg>
    </div>
    </div>
    <p class="key">
      <span style="display:inline-block;width:1.6em;height:0.8em;background:rgba(50,165,55,0.2);border:1px dashed #60815b;vertical-align:middle"></span>
      Normal range
      &nbsp;
      <span style="display:inline-block;width:1.6em;height:0.8em;background:rgba(220,60,50,0.3);vertical-align:middle"></span>
      Anomaly
      &nbsp;
      <span style="display:inline-block;width:1.6em;border-top:2px solid #0b4c3f;vertical-align:middle"></span>
      Value
    </p>
    <p>Hover the chart for exact times and values. Drag to zoom, double-click to reset.</p>
    <p>Range {format_time(@from)} to {format_time(@to)}, {@chart.tier} data.</p>
    """
  end

  # Column data for uPlot: timestamps (ms), values, band edges (nil where there is no
  # band at that time) and Anomaly spans.
  defp chart_json(chart, to) do
    ms = &DateTime.to_unix(&1, :millisecond)
    pts = Enum.filter(chart.points, &is_number(&1.value))
    bands = chart.bands |> Enum.sort_by(&ms.(&1.ts)) |> Enum.map(&{ms.(&1.ts), &1})
    edges = band_edges(pts, bands, nil, [])

    Jason.encode!(%{
      ts: Enum.map(pts, &ms.(&1.ts)),
      value: Enum.map(pts, & &1.value),
      lower: Enum.map(edges, &elem(&1, 0)),
      upper: Enum.map(edges, &elem(&1, 1)),
      spans: Enum.map(chart.markers, &[ms.(&1.start_time), ms.(&1.end_time || to)])
    })
  end

  # For each point, the band in force at its time: the latest band at or before it.
  defp band_edges([], _bands, _current, acc), do: Enum.reverse(acc)

  defp band_edges([p | rest], bands, current, acc) do
    t = DateTime.to_unix(p.ts, :millisecond)
    {past, later} = Enum.split_while(bands, fn {bt, _} -> bt <= t end)
    current = if past == [], do: current, else: past |> List.last() |> elem(1)

    edge =
      case current do
        %{lower_bound: l, upper_bound: u} when is_number(l) and is_number(u) -> {l, u}
        _ -> {nil, nil}
      end

    band_edges(rest, later, current, [edge | acc])
  end

  defp geometry(chart, from, to) do
    t0 = DateTime.to_unix(from, :millisecond)
    span = max(DateTime.to_unix(to, :millisecond) - t0, 1)

    values =
      Enum.map(chart.points, & &1.value) ++
        Enum.flat_map(chart.bands, &[&1.lower_bound, &1.upper_bound])

    values = Enum.filter(values, &is_number/1)
    {lo, hi} = if values == [], do: {0.0, 1.0}, else: Enum.min_max(values)
    hi = if hi == lo, do: lo + 1.0, else: hi

    x = fn ts -> Float.round((DateTime.to_unix(ts, :millisecond) - t0) / span * @width, 1) end
    y = fn v -> Float.round(@height - (v - lo) / (hi - lo) * (@height - 10) - 5, 1) end

    line =
      for %{value: v, ts: ts} <- chart.points, is_number(v), do: "#{x.(ts)},#{y.(v)}"

    bands = Enum.filter(chart.bands, &(is_number(&1.lower_bound) and is_number(&1.upper_bound)))

    band =
      Enum.map(bands, &"#{x.(&1.ts)},#{y.(&1.upper_bound)}") ++
        Enum.map(Enum.reverse(bands), &"#{x.(&1.ts)},#{y.(&1.lower_bound)}")

    markers =
      for m <- chart.markers do
        x1 = max(x.(m.start_time), 0.0)
        x2 = min(x.(m.end_time || to), @width * 1.0)
        %{x: x1, w: max(x2 - x1, 2.0)}
      end

    %{
      width: @width,
      height: @height,
      line: Enum.join(line, " "),
      band: Enum.join(band, " "),
      markers: markers
    }
  end

  attr(:edges, :any, required: true)
  attr(:detail, :any, required: true)

  @doc "What is known about a Series: stored first and last samples, and the Engine's view."
  def series_info(assigns) do
    ~H"""
    <section id="series-info" aria-labelledby="series-info-title">
      <h2 id="series-info-title">About this Series</h2>
      <p :if={@edges == :error} class="error" role="alert">
        The stored samples could not be read.
      </p>
      <dl :if={is_map(@edges)} id="series-edges">
        <dt>First stored value</dt>
        <dd id="first-value">{edge(@edges.first)}</dd>
        <dt>Last stored value</dt>
        <dd id="last-value">{edge(@edges.last)}</dd>
      </dl>
      <p :if={is_nil(@detail)}>Loading what the Engine knows…</p>
      <p :if={match?({:error, _}, @detail)} id="detail-error">
        Engine details are unavailable: {elem(@detail, 1)}.
      </p>
      <dl :if={match?({:ok, _}, @detail)} id="series-detail">
        <dt>Status</dt>
        <dd id="detail-status">{status_text(elem(@detail, 1))}</dd>
        <dt>Pattern</dt>
        <dd id="detail-pattern">{pattern_text(elem(@detail, 1)["seasonality"])}</dd>
        <dt>First seen by the Engine</dt>
        <dd>{format_ms(elem(@detail, 1)["first_ts"])}</dd>
        <dt>Latest value seen</dt>
        <dd id="detail-latest">
          {number(elem(@detail, 1)["latest_value"])} at {format_ms(elem(@detail, 1)["latest_ts"])}
        </dd>
        <dt>Typical gap between samples</dt>
        <dd>{duration_text(elem(@detail, 1)["typical_interval_ms"])}</dd>
        <dt>Last level shift</dt>
        <dd>{format_ms(elem(@detail, 1)["last_level_shift_ts"])}</dd>
        <dt>Open anomaly since</dt>
        <dd>{format_ms(elem(@detail, 1)["open_anomaly_since"])}</dd>
        <dt>Watched side</dt>
        <dd>{elem(@detail, 1)["direction"]}</dd>
        <dt>Sensitivity override</dt>
        <dd>{number(elem(@detail, 1)["sensitivity"])}</dd>
      </dl>
      <button type="button" phx-click="refresh-info">Refresh</button>
    </section>
    """
  end

  attr(:status, :map, required: true)
  attr(:input, :map, required: true)
  attr(:result, :any, default: nil)

  @doc "A form that asks the Engine how one value would be judged."
  def test_value(assigns) do
    ~H"""
    <section id="test-value" aria-labelledby="test-value-title">
      <h2 id="test-value-title">Test a value</h2>
      <p>The Engine scores the value against what it has learned. Nothing is stored.</p>
      <form phx-submit="evaluate" id="test-value-form">
        <label>
          Value <input type="text" name="value" value={@input["value"]} inputmode="decimal" required />
        </label>
        <label>
          Time (UTC, empty for now)
          <input type="datetime-local" name="at" value={@input["at"]} />
        </label>
        <button type="submit" disabled={!@status.engine_ready} phx-disable-with="Asking…">
          Evaluate
        </button>
      </form>
      <span :if={!@status.engine_ready}>Testing is unavailable: the Engine is not ready.</span>
      <p :if={match?({:error, _}, @result)} class="error" role="alert" id="test-error">
        Not evaluated: {elem(@result, 1)}.
      </p>
      <.evaluation :if={match?({:ok, _}, @result)} e={elem(@result, 1)} />
    </section>
    """
  end

  attr(:e, :map, required: true)

  defp evaluation(%{e: %{"scored" => false}} = assigns) do
    ~H"""
    <div id="test-result" role="status">
      <p><strong>Not scored.</strong> {@e["note"]}.</p>
    </div>
    """
  end

  defp evaluation(assigns) do
    ~H"""
    <div id="test-result" role="status">
      <p id="test-verdict">
        <strong>{if @e["anomalous"], do: "Anomalous", else: "Normal"}</strong>
        — score {number(@e["score"])} (anomalous from {number(@e["threshold"])}).
      </p>
      <p>
        Normal range at {format_ms(@e["timestamp"])}: {number(@e["lower"])} to {number(@e["upper"])}, from the {baseline_text(
          @e["baseline"]
        )}.
      </p>
      <p :if={@e["learning"]}>The Series is still learning, so this would not alert yet.</p>
      <p>
        One value alone never opens an anomaly: by default it has to last 3 samples in a row
        or 5 minutes.
      </p>
    </div>
    """
  end

  defp edge(nil), do: "—"
  defp edge(%{ts: ts, value: value}), do: "#{number(value)} at #{format_time(ts)}"

  defp status_text(%{"warming" => true}), do: "loading its history"

  defp status_text(%{"status" => "learning", "learning_ends_at" => ends}) when is_integer(ends),
    do: "learning until #{format_ms(ends)}"

  defp status_text(%{"status" => status}), do: status

  defp pattern_text(nil), do: "none found (values are judged against the last 256)"

  defp pattern_text(%{"period" => period} = s) do
    period = if period == "other", do: "every #{s["period_hours"]} hours", else: period

    case s["strength"] do
      strength when is_number(strength) -> "#{period} (match #{number(strength)})"
      _ -> period
    end
  end

  defp baseline_text("seasonal_daily"), do: "same hour of the day"
  defp baseline_text("seasonal_weekly"), do: "same hour of the week"
  defp baseline_text("seasonal_period"), do: "same point of the repeating cycle"
  defp baseline_text(_), do: "last 256 values"

  defp duration_text(nil), do: "—"
  defp duration_text(ms) when ms < 1_000, do: "#{ms} ms"
  defp duration_text(ms) when ms < 120_000, do: "#{div(ms, 1_000)} s"
  defp duration_text(ms) when ms < 7_200_000, do: "#{div(ms, 60_000)} min"
  defp duration_text(ms), do: "#{div(ms, 3_600_000)} h"

  @doc "A Unix time in ms as UTC text."
  def format_ms(nil), do: "—"

  def format_ms(ms) when is_integer(ms),
    do: ms |> DateTime.from_unix!(:millisecond) |> format_time()

  @doc "A tiny line of the values, left to right (no axes, no text)."
  attr(:values, :list, required: true)
  attr(:width, :integer, default: 120)
  attr(:height, :integer, default: 30)

  def sparkline(assigns) do
    assigns =
      assign(assigns, :points, sparkline_points(assigns.values, assigns.width, assigns.height))

    ~H"""
    <svg
      :if={@points != ""}
      class="graph-row__preview"
      width={@width}
      height={@height}
      viewBox={"0 0 #{@width} #{@height}"}
      role="img"
      aria-label="Last values"
    >
      <polyline points={@points} fill="none" stroke="#0b4c3f" stroke-width="1.5" />
    </svg>
    """
  end

  @doc false
  def sparkline_points([], _width, _height), do: ""

  def sparkline_points(values, width, height) do
    {lo, hi} = Enum.min_max(values)
    span = if hi == lo, do: 1.0, else: hi - lo
    last = max(length(values) - 1, 1)
    pad = 2

    values
    |> Enum.with_index()
    |> Enum.map_join(" ", fn {v, i} ->
      x = if length(values) == 1, do: width / 2, else: i / last * (width - 2 * pad) + pad
      y = height - pad - (v - lo) / span * (height - 2 * pad)
      "#{Float.round(x * 1.0, 1)},#{Float.round(y * 1.0, 1)}"
    end)
  end

  @doc "The Angelweb status icon: ok, not_ok or no_data."
  attr(:status, :atom, required: true)

  def status_icon(assigns) do
    ~H"""
    <img
      :if={@status == :ok}
      src="/assets/angel/images/status-ok.svg"
      width="30"
      height="30"
      alt="OK"
    />
    <img
      :if={@status == :not_ok}
      src="/assets/angel/images/status-error.svg"
      width="30"
      height="30"
      alt="Not OK"
    />
    <img
      :if={@status == :no_data}
      src="/assets/angel/images/status-unknown.svg"
      width="16"
      height="26"
      alt="No data"
    />
    """
  end

  @doc "The graph's own title when it has one, else the Series label."
  def graph_title(%{title: title}, _series) when is_binary(title) and title != "", do: title
  def graph_title(_meta, series), do: series_label(series)

  @doc "UTC time as `YYYY-MM-DD HH:MM:SS UTC`."
  def format_time(nil), do: "—"

  def format_time(%DateTime{} = t),
    do: t |> DateTime.truncate(:second) |> Calendar.strftime("%Y-%m-%d %H:%M:%S UTC")

  @doc "A Series as `name{k=\"v\",...}`."
  def series_label(nil), do: "(unknown Series)"

  def series_label(%{name: name, labels: labels}) do
    case Enum.sort(labels || %{}) do
      [] -> name
      pairs -> name <> "{" <> Enum.map_join(pairs, ",", fn {k, v} -> "#{k}=\"#{v}\"" end) <> "}"
    end
  end

  def number(nil), do: "—"
  def number(v) when is_float(v), do: :erlang.float_to_binary(v, [:compact, decimals: 4])
  def number(v), do: to_string(v)
end
