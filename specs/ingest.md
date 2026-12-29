# Ingest

What the Engine does with incoming metrics. Port 9400. Written from the code and live checks on 2026-12-18 and 2026-12-29. A line marked (unchecked) has no test I know of.

## Prometheus text: `POST /api/v1/push`

- With a valid token, a body in Prometheus text format gets `202` and `{"accepted": n, "rejected_cardinality": m}`.
- A timestamp after the value is read as milliseconds.
- A body that is not valid text gets `400` and the failing line number.
- A body over the size limit gets `413`. An overloaded Engine gets `503`.
- Without a token it gets `401`.

## Angelweb JSON: `POST /api/v1/metric`

- Body fields: `short_name`, `graph_value`, `type` (`g` gauge or `c` counter). Optional: `reporter`, `units`, `min_value`, `max_value`, `graph_type`, `message`.
- A good post gets `201` and `{"message":"Data sent to TimescaleDB"}`.
- A bad post gets `400` and `{"error": {field: [reasons]}}`.
- `graph_value` may be a whole number, a decimal, or a numeric string.
- In `short_name`, characters outside `a-zA-Z0-9_` are dropped. A leading digit gets `_` in front. A name left empty is invalid.
- `reporter` becomes a label.
- Without a token, a post is accepted only when `AUTOANGEL_LEGACY_METRIC_ANONYMOUS=true`. That setting opens this route only.
- `units`, `min_value`, `max_value` and `graph_type` are stored. A later post that leaves one out keeps the stored value.
- A value below `min_value` or above `max_value` writes an event, such as `Value 912 is above max_value 500.0`. (unchecked live)
- After a restart, a post with no limits is not checked until one with limits arrives. (known gap)

## Console relay

- When `AUTOANGEL_CONSOLE_INGEST_URL` is set, the Console answers `POST /api/v1/metric` and passes the body and the `Authorization` header to the Engine, then returns the Engine's reply.
- Not set: `404`. Body over 1 MiB: `413`. Engine down: `502`.

## No other formats

`/api/v1/push/json` was removed on 2026-12-29. See DECISIONS.
