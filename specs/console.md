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
- Fullscreen does not resize the chart. (known gap)
