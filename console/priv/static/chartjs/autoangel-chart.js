/* The Series chart, drawn with Chart.js (vendored next to this file; the Console
 * makes no outside requests).
 *
 * The chart is drawn when the page loads. It does not wait for the LiveView
 * socket, so it works even when the socket cannot connect. The LiveView hook
 * below only redraws it when its data changes.
 *
 * Data comes from the `data-chart` attribute (JSON):
 *   ts      timestamps in ms (UTC)
 *   value   one value per timestamp
 *   lower   lower edge of the normal range per timestamp, or null
 *   upper   upper edge of the normal range per timestamp, or null
 *   spans   [[start_ms, end_ms], ...] anomalies
 *   from/to the range the page asked for, in ms
 *
 * Hover for exact values. Drag to zoom. Double-click to reset.
 */
(function () {
  "use strict";

  var INK = "#0b4c3f";
  var BAND_FILL = "rgba(50,165,55,0.16)";
  var BAND_EDGE = "rgba(96,129,91,0.65)";
  var GRID = "rgba(11,76,63,0.08)";
  var AXIS = "#456158";
  var ALERT = "#a1281f";
  var ALERT_FILL = "rgba(220,60,50,0.14)";
  var FONT = "system-ui, -apple-system, 'Segoe UI', sans-serif";

  var MIN = 60000;
  var HOUR = 60 * MIN;
  var DAY = 24 * HOUR;
  var STEPS = [MIN, 2 * MIN, 5 * MIN, 10 * MIN, 15 * MIN, 30 * MIN, HOUR, 2 * HOUR, 3 * HOUR,
    6 * HOUR, 12 * HOUR, DAY, 2 * DAY, 7 * DAY, 14 * DAY, 30 * DAY, 90 * DAY];
  var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

  function pad(n) { return n < 10 ? "0" + n : String(n); }

  function fmtNum(v) {
    if (v == null) return "-";
    var a = Math.abs(v);
    if (a >= 1e9) return +(v / 1e9).toPrecision(4) + "G";
    if (a >= 1e6) return +(v / 1e6).toPrecision(4) + "M";
    if (a >= 1e4) return +(v / 1e3).toPrecision(4) + "k";
    if (a >= 1000) return v.toFixed(0);
    return String(+v.toPrecision(5));
  }

  function dateStr(ms) { var d = new Date(ms); return d.getUTCDate() + " " + MONTHS[d.getUTCMonth()]; }
  function timeStr(ms) { var d = new Date(ms); return pad(d.getUTCHours()) + ":" + pad(d.getUTCMinutes()); }
  function fullStr(ms) {
    var d = new Date(ms);
    return d.getUTCFullYear() + "-" + pad(d.getUTCMonth() + 1) + "-" + pad(d.getUTCDate()) + " " +
      timeStr(ms) + ":" + pad(d.getUTCSeconds()) + " UTC";
  }

  function tickLabel(ms, step, span) {
    if (step < DAY) return ms % DAY === 0 ? dateStr(ms) : timeStr(ms);
    if (span > 200 * DAY) { var d = new Date(ms); return MONTHS[d.getUTCMonth()] + " " + d.getUTCFullYear(); }
    return dateStr(ms);
  }

  // Ticks on round UTC times: every 15 minutes, 6 hours, 7 days and so on.
  function timeTicks(min, max, target) {
    var want = (max - min) / Math.max(target, 2);
    var step = STEPS[STEPS.length - 1];
    for (var i = 0; i < STEPS.length; i++) { if (STEPS[i] >= want) { step = STEPS[i]; break; } }
    var ticks = [];
    for (var t = Math.ceil(min / step) * step; t <= max; t += step) ticks.push({ value: t });
    return { ticks: ticks, step: step };
  }

  // Round a range out to a round step (1, 2, 2.5, 5 times a power of ten), so the
  // axis starts and ends on round numbers.
  function niceRange(mn, mx) {
    var raw = (mx - mn) / 5, mag = Math.pow(10, Math.floor(Math.log10(raw))), step = mag * 10;
    [1, 2, 2.5, 5, 10].some(function (m) { if (m * mag >= raw) { step = m * mag; return true; } return false; });
    return { min: Math.floor(mn / step) * step, max: Math.ceil(mx / step) * step, step: step };
  }

  // The y range that fits the visible values. The normal range is included only when
  // it is not far wider than the data, so that a wide range cannot flatten the line.
  function yRange(d, lo, hi) {
    var mn = Infinity, mx = -Infinity, bmn = Infinity, bmx = -Infinity;
    for (var i = 0; i < d.ts.length; i++) {
      var t = d.ts[i];
      if (t < lo || t > hi) continue;
      var v = d.value[i];
      if (v != null) { if (v < mn) mn = v; if (v > mx) mx = v; }
      if (d.lower[i] != null) { if (d.lower[i] < bmn) bmn = d.lower[i]; }
      if (d.upper[i] != null) { if (d.upper[i] > bmx) bmx = d.upper[i]; }
    }
    if (mn === Infinity) { mn = 0; mx = 1; }
    var span = mx - mn;
    if (bmn !== Infinity && bmx !== -Infinity) {
      var wide = Math.max(mx, bmx) - Math.min(mn, bmn);
      if (wide <= Math.max(span, 0) * 3) { mn = Math.min(mn, bmn); mx = Math.max(mx, bmx); }
    }
    if (mx === mn) { var h = Math.abs(mn) * 0.05 || 1; mn -= h; mx += h; }
    var pad2 = (mx - mn) * 0.08;
    return niceRange(mn - pad2, mx + pad2);
  }

  // Red bands behind the line, one per anomaly.
  function spansPlugin(state) { return {
    id: "acSpans",
    beforeDatasetsDraw: function (chart) {
      var d = state.d, x = chart.scales.x, a = chart.chartArea, ctx = chart.ctx;
      ctx.save();
      ctx.beginPath();
      ctx.rect(a.left, a.top, a.right - a.left, a.bottom - a.top);
      ctx.clip();
      d.spans.forEach(function (s) {
        var x1 = Math.max(x.getPixelForValue(s[0]), a.left);
        var x2 = Math.min(x.getPixelForValue(s[1]), a.right);
        if (x2 < a.left || x1 > a.right) return;
        ctx.fillStyle = ALERT_FILL;
        ctx.fillRect(x1, a.top, Math.max(x2 - x1, 2), a.bottom - a.top);
        ctx.fillStyle = ALERT;
        ctx.font = "600 11px " + FONT;
        ctx.fillText("Anomaly", x1 + 4, a.top + 13);
      });
      ctx.restore();
    }
  }; }

  // The hover line and the zoom selection.
  function overlayPlugin(state) { return {
    id: "acOverlay",
    afterDatasetsDraw: function (chart) {
      var active = chart.tooltip && chart.tooltip.getActiveElements();
      if (!active || !active.length) return;
      var a = chart.chartArea, ctx = chart.ctx, x = active[0].element.x;
      ctx.save();
      ctx.strokeStyle = "rgba(11,76,63,0.35)";
      ctx.setLineDash([3, 3]);
      ctx.beginPath();
      ctx.moveTo(x, a.top);
      ctx.lineTo(x, a.bottom);
      ctx.stroke();
      ctx.restore();
    },
    afterDraw: function (chart) {
      var sel = state.sel;
      if (!sel) return;
      var a = chart.chartArea, ctx = chart.ctx;
      var x1 = Math.max(Math.min(sel.x0, sel.x1), a.left), x2 = Math.min(Math.max(sel.x0, sel.x1), a.right);
      ctx.save();
      ctx.fillStyle = "rgba(11,76,63,0.10)";
      ctx.strokeStyle = "rgba(11,76,63,0.45)";
      ctx.fillRect(x1, a.top, x2 - x1, a.bottom - a.top);
      ctx.strokeRect(x1, a.top, x2 - x1, a.bottom - a.top);
      ctx.restore();
    }
  }; }

  function show(el, d) {
    var canvas = document.createElement("canvas");
    canvas.setAttribute("role", "img");
    var label = el.querySelector("svg") && el.querySelector("svg").getAttribute("aria-label");
    if (label) canvas.setAttribute("aria-label", label);
    el.innerHTML = "";
    el.appendChild(canvas);

    var n = d.ts.length;
    var from = d.from != null ? d.from : d.ts[0];
    var to = d.to != null ? d.to : d.ts[n - 1];
    if (!(to > from)) { from -= 30 * MIN; to += 30 * MIN; }

    function points(arr) { return d.ts.map(function (t, i) { return { x: t, y: arr[i] }; }); }
    var y0 = yRange(d, from, to);
    var state = { d: d, sel: null };

    var chart = new Chart(canvas, {
      type: "line",
      data: {
        datasets: [
          { label: "Normal high", data: points(d.upper), borderColor: BAND_EDGE, borderWidth: 1,
            borderDash: [4, 4], pointRadius: 0, pointHoverRadius: 0, fill: false, order: 3, spanGaps: false },
          { label: "Normal low", data: points(d.lower), borderColor: BAND_EDGE, borderWidth: 1,
            borderDash: [4, 4], pointRadius: 0, pointHoverRadius: 0, fill: "-1",
            backgroundColor: BAND_FILL, order: 3, spanGaps: false },
          { label: "Value", data: points(d.value), borderColor: INK, borderWidth: 2, tension: 0,
            pointRadius: n <= 150 ? 2.5 : 0, pointHoverRadius: 5, pointBackgroundColor: "#fff",
            pointBorderColor: INK, pointBorderWidth: 1.5, pointHoverBackgroundColor: INK, fill: false, order: 1 }
        ]
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        animation: false,
        parsing: false,
        normalized: true,
        interaction: { mode: "index", intersect: false, axis: "x" },
        layout: { padding: { top: 8, right: 12, bottom: 0, left: 0 } },
        scales: {
          x: {
            type: "linear", min: from, max: to,
            grid: { color: GRID }, border: { color: GRID },
            ticks: {
              color: AXIS, font: { family: FONT, size: 11 }, autoSkip: false, maxRotation: 0,
              callback: function (v) { return tickLabel(v, this.$step || HOUR, this.max - this.min); }
            },
            afterBuildTicks: function (scale) {
              var r = timeTicks(scale.min, scale.max, Math.floor(scale.width / 90));
              scale.ticks = r.ticks;
              scale.$step = r.step;
            }
          },
          y: {
            min: y0.min, max: y0.max,
            grid: { color: GRID }, border: { display: false },
            ticks: { color: AXIS, font: { family: FONT, size: 11 }, stepSize: y0.step,
              callback: function (v) { return fmtNum(v); } }
          }
        },
        plugins: {
          legend: { display: false },
          tooltip: {
            mode: "index", intersect: false, displayColors: false,
            backgroundColor: "rgba(255,255,255,0.97)", titleColor: INK, bodyColor: "#1f2a26",
            borderColor: "#9db39d", borderWidth: 1, padding: 10, cornerRadius: 6,
            titleFont: { family: FONT, weight: "600" }, bodyFont: { family: FONT },
            filter: function (item) { return item.dataset.label === "Value"; },
            callbacks: {
              title: function (items) { return fullStr(items[0].parsed.x); },
              label: function (item) { return "Value: " + fmtNum(item.parsed.y); },
              afterBody: function (items) {
                var i = items[0].dataIndex, t = d.ts[i], out = [];
                out.push(d.lower[i] == null ? "Normal range: none yet"
                  : "Normal range: " + fmtNum(d.lower[i]) + " to " + fmtNum(d.upper[i]));
                if (d.spans.some(function (s) { return t >= s[0] && t <= s[1]; })) out.push("Inside an anomaly");
                return out;
              }
            }
          }
        }
      },
      plugins: [spansPlugin(state), overlayPlugin(state)]
    });

    function setRange(lo, hi) {
      var y = yRange(d, lo, hi);
      chart.options.scales.x.min = lo;
      chart.options.scales.x.max = hi;
      chart.options.scales.y.min = y.min;
      chart.options.scales.y.max = y.max;
      chart.options.scales.y.ticks.stepSize = y.step;
      chart.update("none");
    }

    // Drag to zoom, double-click to reset.
    function px(e) { return e.clientX - canvas.getBoundingClientRect().left; }
    canvas.style.cursor = "crosshair";
    canvas.addEventListener("pointerdown", function (e) {
      var a = chart.chartArea, x = px(e);
      if (x < a.left || x > a.right) return;
      state.sel = { x0: x, x1: x };
      canvas.setPointerCapture(e.pointerId);
    });
    canvas.addEventListener("pointermove", function (e) {
      if (!state.sel) return;
      state.sel.x1 = px(e);
      chart.draw();
    });
    canvas.addEventListener("pointerup", function () {
      var sel = state.sel;
      state.sel = null;
      if (sel && Math.abs(sel.x1 - sel.x0) > 8) {
        var a = chart.chartArea, xs = chart.scales.x;
        var p0 = Math.max(Math.min(sel.x0, sel.x1), a.left), p1 = Math.min(Math.max(sel.x0, sel.x1), a.right);
        var lo = xs.getValueForPixel(p0), hi = xs.getValueForPixel(p1);
        if (hi > lo) { setRange(lo, hi); return; }
      }
      chart.draw();
    });
    canvas.addEventListener("dblclick", function () { setRange(from, to); });
    return chart;
  }

  function destroy(el) {
    if (el._ac) { el._ac.chart.destroy(); el._ac = null; }
  }

  function draw(el) {
    var raw = el.dataset.chart;
    if (!raw || typeof Chart === "undefined") return;
    if (el._ac && el._ac.raw === raw) return;
    if (el._fallback == null) el._fallback = el.innerHTML;
    destroy(el);
    try {
      el._ac = { raw: raw, chart: show(el, JSON.parse(raw)) };
    } catch (err) {
      // Keep the plain SVG and say why the chart is not interactive.
      el.innerHTML = el._fallback;
      var note = document.createElement("p");
      note.className = "error";
      note.setAttribute("role", "alert");
      note.textContent = "The interactive chart could not be drawn: " + (err && err.message ? err.message : err);
      el.appendChild(note);
      if (window.console) console.error("chart", err);
    }
  }

  // The LiveView hook. It redraws when the data changes, for example on a new range.
  window.AutoangelChart = {
    mounted: function () { draw(this.el); },
    updated: function () { draw(this.el); },
    destroyed: function () { destroy(this.el); }
  };

  // Draw on load, without the LiveView socket.
  function drawAll() {
    var els = document.querySelectorAll("[data-chart]");
    for (var i = 0; i < els.length; i++) draw(els[i]);
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", drawAll);
  else drawAll();
})();
