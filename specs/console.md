# Console

The web pages. Port 4000 in the container. The Console reads the database and never writes to it. A line marked (unchecked) has no test I know of.

- Every page needs the login, except `/healthz` and the legacy relay `POST /api/v1/metric` (the Engine decides there).
- `AUTOANGEL_CONSOLE_ORIGINS` lists the public https origins the live socket accepts, for use behind an SSL terminator.

## `/graphs`

- One row per series: a status icon (ok, not ok, no data), the bare metric name, and a sparkline of the last 30 values.
- Hovering the name shows the labels.
- A row opens `/series/<id>`.
- A filter box narrows the rows by name.
- Not ok: an open anomaly, or the latest value outside `min_value` or `max_value`. No data: no value, or the series is silent.
- A database failure shows "The database could not be read" and keeps the page up.

## `/graphs/:name`

- One series with that exact name redirects to its page.
- Several (for example one per `reporter`) show a list to choose from.

## Series page

- Shows the title, notes, the newest 10 events, range buttons, play and pause for a live redraw every 10 seconds, and fullscreen.
- "Edit title and notes" saves through the Engine (`POST /api/v1/graph`), not the database.
- The chart is drawn by Chart.js (vendored in `console/priv/static/chartjs/`). It is drawn when the page loads and does not wait for the LiveView socket. If it cannot be drawn, the plain SVG stays and a message says why.
- The x axis is the requested range, in UTC, with ticks on round times. The y axis fits the visible values and starts and ends on round numbers. The normal range is included only when it is not much wider than the data.
- Hovering shows the exact time, the value, the normal range, and whether the point is inside an anomaly. Dragging zooms. A double-click resets.
- Anomalies are red bands with a label. The normal range is a green band.
- Fullscreen resizes the chart.
- `/help` explains every state, kind, classification, score, Baseline type, correlation and status word. The text lives in `console/lib/console/glossary.ex`. (checked: `console_live_test.exs`, "help")
- In the Anomalies table and the Anomaly page, each of those words is a dotted link with a hover tip. It opens its entry on `/help`. (checked: `console_live_test.exs`)
- When the Engine adds a kind, classification or Baseline type, add its glossary entry. `console_help_test.exs` lists the current ones.
