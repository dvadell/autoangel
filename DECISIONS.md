# Decisions

Dated entries. Never edit an old one. Add a new entry that replaces it.
Benchmark numbers from the first spikes are in `docs/decisions.md`.

## 2026-12-29: The series chart uses Chart.js, drawn on page load

Replaced uPlot. The old chart was drawn only after the LiveView socket connected, so with no socket (a proxy that blocks WebSockets, or an origin error) it stayed a plain SVG with no axes, hover or zoom. The new chart is drawn on page load, and the socket only updates it. Chart.js is vendored, so there are still no outside requests. Rejected: Chart.js zoom and date adapters (extra files for little gain). Ticks and drag-to-zoom are our own code.

## 2026-12-29: No scraping

It only takes pushes. Rejected: a pull mode like Prometheus.

## 2026-12-29: Console uses a read-only database login by default

Not built yet. See BACKLOG.

## 2026-12-29: `/api/v1/push/json` removed

Two formats remain: Prometheus text at `/api/v1/push`, and Angelweb JSON at `/api/v1/metric`. The Autoangel JSON added nothing the Prometheus text does not cover.

## 2026-12-29: Credo plugins

Added `excellent_migrations`, `ex_slop`, `credo_contrib`, `extra_credo`, `jump_credo_checks` and `oeditus_credo`, with one shared `.credo.exs`. `NoUnsupervisedProcesses` is off, because fire-and-forget tasks and `start_link` functions are valid. Because the ExtraCredo plugin force-enables all its checks, they are listed by hand in `.credo.exs` and that rule is left out. Many `oeditus_credo` security and telemetry checks gave false alarms. They are disabled inline with a reason.

## 2026-12-29: CI runs as parallel jobs

One quality job per project, caches for deps and Dialyzer PLTs, a prebuilt `cargo-audit`, and a TimescaleDB for the integration tests. Build jobs no longer wait for quality. Publish waits for all. Rejected for now: caching Docker layers, because the Dockerfiles compile everything in one step.

## 2026-12-27: Use Autoangel from `elixir_stage` as a submodule plus images

Rejected: path dependencies (they need an "embedded" mode and a shared `mix.lock`), and moving both apps into one umbrella (Autoangel would stop being standalone).

## 2026-12-23: `AUTOANGEL_CONSOLE_ORIGINS`

Behind an SSL terminator the Console sees plain http, so its live socket refused the public origin. The setting lists the public origins it accepts.

## 2026-12-19: Console relays legacy probes

The Console answers `POST /api/v1/metric` and passes it to the Engine, so only the Console has to be public. It is off until `AUTOANGEL_CONSOLE_INGEST_URL` is set.

## 2026-12-18: Merge with Angelweb

- Autoangel keeps its own interface and adds the Angelweb one. Old probes only change host and port.
- Angelweb's forecast is dropped. Autoangel's anomaly detection stays.
- Anonymous posts are allowed only with `AUTOANGEL_LEGACY_METRIC_ANONYMOUS=true`.
- Floats are accepted.
- Old Angelweb data is not imported.
- The Engine owns graph data (title, notes, limits, events). The Console never writes to the database. Edits go Console, then control API, then Engine.
- The look is Angelweb's green list style, extended to the series page (variant C).

## 2026-12-17: Detectors are plugins

One file per algorithm. `AUTOANGEL_DETECTOR` picks one, and the default is `robust`. No `config/` folder for it. An unknown name stops the Engine at start.

## 2026-12-17: Telegram is set with environment variables

`AUTOANGEL_TELEGRAM_BOT_TOKEN` and `AUTOANGEL_TELEGRAM_CHAT_ID`, both or neither. They work in dev and in containers.

## Rust in the Engine

Rust and Rustler are fine in the Engine. The Console release has no Rust.
