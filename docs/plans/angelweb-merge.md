# Plan: Autoangel supersedes Angelweb

Goal: a client that sends probes to Angelweb (`POST /api/v1/metric`) can send to Autoangel with only a new host and port. Autoangel also gets Angelweb's pages and look. Autoangel keeps its own interfaces.

Status (2026-12-19): PR1 to PR7 are built and committed on main, not pushed. PR4, PR5 and PR6 wait for the operator's review. Speed checks (perf boxes) are not measured.

## What Angelweb is (read from `dvadell/angelweb` main, 1 commit)

| Part | Facts |
|---|---|
| Ingest | `POST /api/v1/metric`, JSON, no auth. Fields: `short_name`, `graph_value` (integer), `type` (`g` or `c`, default `g`), `units`, `reporter`, `message`, `min_value`, `max_value`, `graph_type`. |
| Replies | 201 `{"message":"Data sent to TimescaleDB"}`. 400 `{"error": {field: [msgs]}}`. |
| Side effects | Creates or updates the graph row. A value outside min/max writes an event. Broadcasts the point to open pages. |
| Storage | Tables `graphs`, `events`, `metrics` (hypertable, 1 day raw retention), views `metrics_1min` (1 week) and `metrics_1hour`. |
| Pages | `/graphs` (status icon, name, sparkline, filter). `/graphs/:id` (chart, hour/day/week/month, play/pause, fullscreen, edit form, notes, events, debug, forecast). |
| Forecast | Separate Python service (FastAPI): `/forecast/{metric}`, `/detect_anomalies/{metric}`. |
| Helper | `Angel.Junior.trace/2`, an in-app timing helper. |

## What Autoangel has today

- Engine ingest on port 9400: `POST /api/v1/push` (Prometheus text; `/api/v1/push/json` was removed later). Bearer or basic auth is required.
- Control API on 9401. Console on 4000 reads the database with a read-only role and never writes.
- A Series is a name plus labels. Angelweb has a name only.
- The Console already has a Series page with uPlot, anomaly spans, "Test a value" and "About this Series".

## Decisions the plan makes (change them before "go")

1. **Same contract, same shapes.** The new route returns Angelweb's status codes and bodies. It accepts more than Angelweb does (floats, operator ruling: OK), never less.
2. **Auth is opt-in.** Operator ruling: anonymous posts are OK. Angelweb takes them. Autoangel accepts them only when `AUTOANGEL_LEGACY_METRIC_ANONYMOUS=true`. Default is the existing bearer or basic auth. A client that sends a token works either way.
3. **Where it lives.** The route is on the Engine ingest listener (9400), next to `/api/v1/push`. The old Angelweb port 4000 is not reused (your notebook already uses 4000 to 4010).
4. **Metadata belongs to the Engine.** The Console is read-only by design. Editing a graph's title, notes or limits goes Console to Control API to Engine to database.
5. **Mapping.** `short_name` becomes the Series name. `type` `g` is a gauge and `c` a counter. `reporter` becomes the label `reporter`. `units`, `graph_type`, `min_value`, `max_value` go to graph metadata, not labels, so they do not split a Series.
6. **Forecast is dropped.** Operator ruling: drop Angelweb's forecast, keep Autoangel's anomaly detection. The forecast button, `show_forecast` state and Python service are not ported.
7. **Old Angelweb data is not migrated.** Operator ruling: not needed.

## Dependency graph

```
PR1 compat route ─┬─> PR2 metadata + events ──┬─> PR4 /graphs list ──┐
                  │                            └─> PR5 /graphs/:name ─┼─> PR7 docs + retire
                  └─> PR3 range check -> events ──────────────────────┘
PR6 look and feel (CSS/layout) ──> PR4, PR5 (branches from trunk, lands first)
```

PR1 and PR6 are independent and branch from trunk. PRs that change what the user sees (4, 5, 6) wait for the operator's review before merge.

## PR1. `POST /api/v1/metric` on the Engine

- [ ] Depends on: none
- [ ] Files: `engine/apps/autoangel_core/lib/autoangel/ingest.ex`, new `ingest/legacy_metric.ex`, `config.ex`, `docs/engine.md`, tests
- [ ] Change: parse the Angelweb payload, map it to one Sample (decision 5), run it through the normal `process_samples`. Reply 201 or 400 in Angelweb's shapes. Add the opt-in anonymous switch.
- [ ] Result you see: the README `curl` from Angelweb works against port 9400 and a Series appears in the Console.
- [ ] Unit: contract tests built from Angelweb's own schema rules (missing `short_name`, bad `type`, non-number value, defaults). Error body keys match.
- [ ] Live: run Angelweb's curl example, plus one with `"type":"c"`, against a running stack. Pass: HTTP 201, exact body, Series visible, counter scored as a rate.
- [ ] Perf: metric is posts per second on `/api/v1/push/json` versus `/api/v1/metric`. Measure trunk first. Fail if the new route is more than 10 percent slower.

## PR2. Graph metadata and events in the Engine

- [ ] Depends on: PR1
- [ ] Files: `autoangel_tsdb` migration, new `Autoangel.Graphs` module, Control API routes
- [ ] Change: tables `graph_meta` (name, title, notes, units, min, max, graph_type) and `graph_events` (name, text, at). Create or update from the PR1 payload, as Angelweb does. Grant read on both tables to the read-only role (re-run `docs/readonly-role.sql` after the migration). The Control API edit call moves to PR5, where the edit form needs it.
- [ ] Result you see: posting with `units` and `min_value` stores them. Rows stay put when a later post omits a key.
- [ ] Unit: create, update, partial update keeps old values, a repeat write changes nothing.
- [ ] Live: post with units and limits, read the row back from the database.
- [ ] Perf: ingest rate with metadata writes versus PR1. Fail if more than 10 percent lower. Writes must not run per sample when nothing changed.

## PR3. Range check writes events

- [ ] Depends on: PR1, PR2
- [ ] Change: a value below min or above max writes an event "Value X is below min_value Y" (same text as Angelweb). The row is separate from anomalies. Autoangel's detector is not touched.
- [ ] Unit: below, above, equal to the limit, no limits.
- [ ] Live: post an out-of-range value, see the event row and the same text.
- [ ] Perf: none expected. Check ingest rate once, same bar as PR2.

## PR6. Look and feel

- [ ] Depends on: none
- [ ] Files: Console layout and CSS (`console/lib/console/components.ex`, static assets)
- [ ] Change: take Angelweb's colors, fonts, header, card and table styles. First step is a throwaway prototype page (per the prototype playbook) with screenshots of both apps side by side. Real change follows the operator's pick.
- [ ] Result you see: existing Console pages in the Angelweb style.
- [ ] Unit: component render tests still pass.
- [ ] Live: screenshots of every Console page at phone and desktop width.
- [ ] Perf: page weight before and after, fail if more than 20 percent heavier.

## PR4. `/graphs` list

- [ ] Depends on: PR2, PR6
- [ ] Change: a page with status icon, name, 30-point sparkline, and a filter box. Status: `ok` (latest in range), `not_ok` (out of range or open anomaly), `no_data`. Link to the Series page.
- [ ] Unit: status rules, filter.
- [ ] Live: 3 series (ok, out of range, silent). Pass: the three icons show.
- [ ] Perf: render time with 1,000 Series. Measure first with the current Series list as baseline.

## PR5. `/graphs/:name` page

- [ ] Depends on: PR2, PR3, PR6
- [ ] Change: add what the Series page lacks: hour/day/week/month buttons, play/pause live updates, fullscreen, title and notes edit form (through the Control API), events list, notes block, debug block. Keep Autoangel's anomaly spans, "Test a value" and "About this Series". Live updates come from polling the database, because the Console has no push channel from the Engine.
- [ ] Unit: range query picks raw, 1 min or 1 hour source by range (Angelweb's retention windows).
- [ ] Live: drive the page in a browser: change range, pause, edit title, see the new point arrive within the poll time.
- [ ] Perf: query time for the month range on a loaded database. Baseline is the current page's query.

## PR7. Docs and retire

- [ ] Depends on: PR1 to PR6
- [ ] Change: migration note for Angelweb users (change host and port), compose file with the legacy route on, README of Angelweb marked as superseded.
- [ ] Live: take Angelweb's own test client or curl script, point it at Autoangel, pass unchanged but for the URL.

## Open questions

None. The operator ruled on all four (forecast dropped, anonymous posts OK, floats OK, no data import).

## What stays unproven

- Whether Angelweb has clients using fields not in its schema (the payload cast ignores unknown fields; the plan does too).
- The Angelweb page look was read from code, not screenshots. PR6 starts with real screenshots.
- No measurement has been taken yet. Every perf box needs its trunk baseline first.
