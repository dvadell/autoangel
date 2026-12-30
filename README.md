# Autoangel

A sink for metrics. Send numbers to it and see them, with no setup per metric. It alerts you when a value looks abnormal.

- Why it exists and what it will not do: [PRODUCT.md](PRODUCT.md)
- Run it: [docs/engine.md](docs/engine.md), [docs/console-and-cli.md](docs/console-and-cli.md), `compose.stack.yml`
- What it does today: [specs/](specs/)
- What is next: [BACKLOG.md](BACKLOG.md). Why things are the way they are: [DECISIONS.md](DECISIONS.md)
- Checks before a commit: `scripts/quality_gate.sh`

## MCP

The Console serves MCP at `POST /mcp` (for example `https://angel.io.ardor.link/mcp`). Send `Authorization: Bearer <token>`. The token is the Console's `AUTOANGEL_CONSOLE_MCP_TOKEN` setting (in the compose file or `.env`). It must differ from the web password. Details: [docs/console-and-cli.md](docs/console-and-cli.md).
