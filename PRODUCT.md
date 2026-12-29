# Autoangel: product

Draft written by the agent from the code and our chats. Lines marked **[guess]** are not confirmed. Correct them.

## Who it is for

One person (Diego) and the agent working with him. It runs on his own server. It is not built for other users or teams. **[guess]**

## The problem

I want to send numbers from my machines and scripts to one place and see them, with no setup per metric. I want a message when a number looks wrong, without writing a threshold for each one.

## What it does, in one paragraph

A metric is accepted when it first arrives. It appears in a list and gets a chart. The Engine learns what is normal for each series, from that series' own past values. When a value is clearly abnormal, it opens an anomaly and sends an alert (Telegram, email, webhook, ntfy, Slack, Discord).

## How it fits together

- **Engine:** takes metrics, detects anomalies, sends alerts, writes to TimescaleDB.
- **Console:** web pages and an MCP server. It reads the database. It never writes to it. Edits go to the Engine.
- **CLI:** wraps a command and pushes its result.
- **Detector:** one file per algorithm. The default is `robust`. `AUTOANGEL_DETECTOR` picks it.

## It must stay true

- No per-metric configuration is needed for a metric to be shown and judged.
- Old Angelweb probes work by changing only the host and port.
- One odd value alone does not raise an alert. More evidence is better than a false alarm, most of all for seasonal data.
- The Console never writes to the database.
- The Console reads the database with a read-only login by default. (Decided 2026-12-29. Not built yet. See BACKLOG.)

## What it deliberately won't do **[guess]**

- No forecasting. The Angelweb forecast was dropped.
- No query language like PromQL, and no Grafana data source.
- No scraping, ever. It only takes pushes. (Decided 2026-12-29.)
- No users, roles or teams. One Console login.
- No import of old Angelweb data.

## Open questions

- Do all six alert channels work for real? I use all of them and have tested none yet. See BACKLOG.
