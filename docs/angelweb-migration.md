# Moving from Angelweb to Autoangel

Autoangel takes Angelweb's probes and has its pages. Old Angelweb data is not moved.

## 1. Point the probes at Autoangel

Change only the host and the port. The path stays `/api/v1/metric`.

| | Angelweb | Autoangel |
|---|---|---|
| Probe URL | `http://host:4000/api/v1/metric` | `http://host:9400/api/v1/metric` |
| Pages | `http://host:4000/graphs` | `http://host:4020/graphs` (Console) |
| Login for probes | none | none if `AUTOANGEL_LEGACY_METRIC_ANONYMOUS=true`, else `Authorization: Bearer <token>` |

`compose.stack.yml` sets the anonymous switch and publishes the ports on `127.0.0.1` only.
Take the switch out if you publish them.

### Only the Console online

Set `AUTOANGEL_CONSOLE_INGEST_URL` to the Engine's ingest address (in compose,
`http://engine:9400`). The Console then also answers `POST /api/v1/metric` and passes
each probe, with its `Authorization` header, to the Engine. Probes use the Console's
address, for example `https://angel.example.com/api/v1/metric`, and the Engine ports
stay private.

The Console does not ask probes to log in. The Engine decides: it takes the ingest
token, or no token when the anonymous switch is on. Then anyone who can reach the
Console can post values. Bodies over 1 MiB get `413`; a stopped Engine gives `502`.

## 2. Check one probe

```sh
curl -i -X POST "http://127.0.0.1:9400/api/v1/metric" -H "Content-Type: application/json" \
  -d '{"short_name": "example_metric", "graph_value": 43, "reporter": "dummy_reporter"}'
```

Expect `201` and `{"message":"Data sent to TimescaleDB"}`. Then open `/graphs` in the Console.

## What is the same

- Fields: `short_name`, `graph_value`, `type` (`g` or `c`), `reporter`, `units`, `min_value`, `max_value`, `graph_type`.
- Replies: `201` with the message, or `400` with `{"error": {"<field>": ["<why>"]}}`.
- The name loses every character outside `a-zA-Z0-9_`.
- A value outside min and max writes an event.
- Pages: `/graphs` (status icon, name, sparkline, filter) and `/graphs/<name>`.
- On the graph page: ranges, play and pause, fullscreen, title and notes, events.

## What is different

- **Decimals** are accepted for `graph_value`. Angelweb took whole numbers only.
- **Counters** (`type: "c"`) are scored by their rate.
- **Anomalies** come from Autoangel's detector. Angelweb's forecast and its Python service are gone.
- **A name can have several Series.** `reporter` is a label, so two reporters of one name are two Series. `/graphs/<name>` lists them.
- **Retention** follows Autoangel's settings (14 days raw by default). Angelweb kept 1 day raw.
- **Limits are kept in memory.** After an Engine restart, a probe without `min_value` or `max_value` is not range-checked until one with limits arrives.
- **The Console is read-only.** Title and notes are saved through the Engine.
- **After the Engine moves to schema 4**, run `docs/readonly-role.sql` again so the Console can read the new tables.

## Retire Angelweb

1. Point every probe at Autoangel and check `/graphs`.
2. Stop the Angelweb containers.
3. Add this line at the top of Angelweb's `README.md`:

   > Superseded by [Autoangel](https://github.com/dvadell/autoangel). Probes use the same `POST /api/v1/metric`.

Undo: start the Angelweb containers again and point the probes back.
