# Agent Instructions

Detailed implementation notes for AI coding agents (OpenCode, Claude Code, etc.). Each file focuses on a specific subsystem or a cross-cutting invariant — maintenance workflows, gotchas, edge cases, and context that doesn't fit in [`AGENTS.md`](../../AGENTS.md).

Unlike the files under [`docs/decisions/`](../decisions/README.md), these documents do not track the history or rationale of technical choices. They are **operational snapshots** of how the code currently works. They should be updated when the corresponding subsystem changes.

No two files should contradict each other — if an agent finds a discrepancy, it should flag it.

Files are loaded on demand by the agent toolchain.

- [`activity.md`](./activity.md) — consent-gated activity audit: tables, capture, deletion, admin and user pages
- [`agent-documentation.md`](./agent-documentation.md) — where agent rules, skills and reference docs live
- [`api-schemas.md`](./api-schemas.md) — request-body schemas (valibot) shared by the REST API routes and the OpenAPI generator
- [`application-architecture.md`](./application-architecture.md) — the application architecture: label truth, the graph, writes, database schema, naming
- [`consent.md`](./consent.md) — consent collection: the YAML input, the database configuration, grace, defaults, the banner and the effective contract
- [`i18n.md`](./i18n.md) — Paraglide JS i18n implementation details
- [`jobs.md`](./jobs.md) — asynchronous jobs, claim loop, retries, heartbeat and cron schedules
- [`node-paradigms.md`](./node-paradigms.md) — JavaScript style in practice, approved exceptions and review questions
- [`sql-functions.md`](./sql-functions.md) — stored functions (`sqls/functions.sql`) reloaded on every migrate
