# Rules for the agent

1. Read [PRODUCT.md](PRODUCT.md) first. Do not build what its "won't do" list rules out.
2. Before you change behavior, read the file for that area in [specs/](specs/). If your change makes a line false, change the line in the same commit.
3. Before you propose a design, read [DECISIONS.md](DECISIONS.md). Do not reopen a settled choice. If you think one is wrong, say so and wait.
4. New ideas go in [BACKLOG.md](BACKLOG.md) as one line. Do not build them unasked.
5. When a choice is made, add a dated entry to DECISIONS.md. Never edit an old entry. Add a new one that replaces it.
6. Run `scripts/quality_gate.sh <gate>` for the project you touched. Gates: engine, console, schema, replay, faults, rust.
7. Do not push. The git login on this machine cannot push. Diego pushes.
