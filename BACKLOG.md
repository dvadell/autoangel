# Backlog

One line per idea. Add new ones at the bottom of the right section.

## Now

- Test every alert channel for real: email, Telegram (including the "mute" and "this was normal" buttons), webhook, ntfy, Slack, Discord.
- Console reads the database with a read-only login by default (`docs/readonly-role.sql`), in compose and docs.
- First CI run of the new `ci.yml`: check the caches and the TimescaleDB job.

## Next

- Update vulnerable Hex deps: plug, phoenix, phoenix_live_view, db_connection, hpax, decimal, postgrex.
- `cargo update -p serde` (yanked 1.0.229).
- Fix the compile warnings in the Engine tests (unused defaults, unused alias, ungrouped clauses).
- Measure speed: `/graphs` with 1,000 series, and a month range on a loaded database.
- Live check that an out-of-range value writes an event (PR3).
- Limit how often range events are written. A probe that breaks the limit every second fills the table.
- Move the Dispatcher alert task under a `Task.Supervisor`.
- Test an alert end to end, from a real anomaly to a message.

## Later

- Faster Docker builds: copy `mix.exs` and `mix.lock` first, so the deps layer is cached.
- `replay` tests take 104 s because each test boots the whole app. Share the setup.
- Show a "debug" block on the series page, as Angelweb did.
- Make fullscreen resize the chart.
- Look at the `NPlusOneQuery` check, and whether it sees `Console.Data`.
