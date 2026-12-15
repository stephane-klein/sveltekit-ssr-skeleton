# Architecture Decision Records

Key architectural decisions in this project. Each record describes the context, options considered, and the chosen approach, following the [MADR](https://adr.github.io/madr/) convention.

Files are named `YYYY-MM_NNN-short-description.md` where `YYYY-MM` is the decision month and `NNN` is a zero-padded sequence number. A French translation, when present, is named `<record>.fr.md`.

- [`2026-07_001-paraglide-i18n.md`](./2026-07_001-paraglide-i18n.md) — Internationalization with Paraglide JS
- [`2026-11_002-single-sql-function-per-page-render.md`](./2026-11_002-single-sql-function-per-page-render.md) — One stored SQL function (CTE + JSON) per page render ([en français](./2026-11_002-single-sql-function-per-page-render.fr.md))
- [`2026-11_003-agent-documentation-layers.md`](./2026-11_003-agent-documentation-layers.md) — Three layers for agent instructions
- [`2026-11_004-application-architecture.md`](./2026-11_004-application-architecture.md) — Application architecture: URL and database schema rather than technical layers ([en français](./2026-11_004-application-architecture.fr.md))
- [`2026-11_005-postgresql-job-queue.md`](./2026-11_005-postgresql-job-queue.md) — PostgreSQL-backed job queue and cron scheduler ([en français](./2026-11_005-postgresql-job-queue.fr.md))
- [`2026-12_006-user-sync-roles-and-lineage.md`](./2026-12_006-user-sync-roles-and-lineage.md) — Roles and invitation lineage in the admin user sync
- [`2026-12_007-activity-audit.md`](./2026-12_007-activity-audit.md) — Consent-gated activity audit with visits, presence slots and daily counts
