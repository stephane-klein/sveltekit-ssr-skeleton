---
status: accepted
date: 2026-11-27
decision-makers: Stéphane Klein
ai-assistants: DeepSeek V4.1 Flash (OpenCode Go)
discussion: stephane-beads-e68
---

# ADR 005 — PostgreSQL-backed job queue and cron scheduler

## Context and Problem Statement

The SvelteKit SSR skeleton has no way to run an action outside an HTTP request. I
have no queue, no worker, and no scheduled task. A slow action, such as sending an
email, running an import, or cleaning data, either blocks the HTTP response or
stays a command I run by hand.

I must cover two needs:

- one-shot jobs, triggered by a route or a script;
- recurring actions, described by a cron expression.

I want the queue stored in PostgreSQL. This is a framing constraint, not an
option: the project already uses PostgreSQL directly, without an ORM, and I do not
want to add Redis or another service to operate.

I want the worker to run in two ways with the same business code:

- in the web process started by `node build/index.js`, optionally;
- in a separate container.

I want the web process to start without a worker. The in-process mode is opt-in.
The separate container is the standard mode.

I want the cron to stay correct when two workers run. When I kill a worker in the
middle of a job, I want the behavior documented: retry, loss, or replay. I want
the handlers to know what this implies.

## Decision Drivers

Here are the criteria that guided me toward this choice:

- No new external service: I want the queue and the worker to use PostgreSQL. The
  worker is an application process, not a third-party service to operate.
- If possible, one database library: the existing `postgres` pool, with
  `pg-metrics`, `waitForDb`, and `sql.end`.
- If possible, one migration system and one consolidated schema: `postgres-shift`,
  `sqls/migrations/`, and `sqls/schema.sql`.
- The worker runs in the web process or in a separate container with the same
  code. The web process starts without a worker by default.
- Easy integration into the project, without a large refactoring.

## Considered Options

I considered three options:

- **A. [pg-boss](https://github.com/timgit/pg-boss) 12.40.0** — a complete
  PostgreSQL queue library.
- **B. [graphile-worker](https://github.com/graphile/worker) 0.18.0** — a
  PostgreSQL queue library with a SQL-first job API.
- **C. A `jobs` table and a `scheduled_tasks` table, with
  [croner](https://github.com/Hexagon/croner) 11.0.1** — the queue is written in
  the project's SQL.

I collected the facts below on 2026-11-27 from npm and the GitHub API.

| Option                                                     | Version       | License              | Economic model                                                     | Queue storage                                              | Locking                                                          | Cron                          | Maintenance                                    |
| :--------------------------------------------------------- | :------------ | :------------------- | :----------------------------------------------------------------- | :--------------------------------------------------------- | :--------------------------------------------------------------- | :---------------------------- | :--------------------------------------------- |
| A. [pg-boss](https://github.com/timgit/pg-boss)            | 12.40.0       | MIT                  | Community: one maintainer, sponsors, no paid edition               | `pgboss` schema, owned by the library                      | `FOR UPDATE SKIP LOCKED`                                         | cron and RRULE                | 4,167 stars, 11 open issues, pushed 2026-11-27 |
| B. [graphile-worker](https://github.com/graphile/worker)   | 0.18.0        | MIT core             | Open Core: Worker Pro is proprietary, from 25 to 100 USD per month | `graphile_worker` schema, private tables and a `jobs` view | `FOR UPDATE SKIP LOCKED`                                         | crontab with `known_crontabs` | 2,455 stars, 47 open issues, pushed 2026-11-25 |
| C. Home-made + [croner](https://github.com/Hexagon/croner) | croner 11.0.1 | Project code and MIT | —                                                                  | `jobs` and `scheduled_tasks`                               | `FOR UPDATE SKIP LOCKED` and a compare-and-swap on `next_run_at` | croner computes `next_run_at` | The project owns the code                      |

I evaluated the scheduler libraries separately. None of them persists a queue:
they can only evaluate or trigger cron expressions.

| Library                                     | Version | Persistence | What it can do here                                |
| :------------------------------------------ | :------ | :---------- | :------------------------------------------------- |
| [croner](https://github.com/Hexagon/croner) | 11.0.1  | none        | compute `next_run_at`; retained for option C       |
| cron-schedule                               | 8.0.1   | none        | compute schedules; not retained                    |
| node-cron                                   | 4.6.0   | none        | trigger in memory; not retained                    |
| node-schedule                               | 2.1.2   | none        | trigger in memory; not retained                    |
| toad-scheduler                              | 4.2.0   | none        | trigger in memory; depends on croner; not retained |
| bree                                        | 9.2.9   | none        | worker threads and cron in memory; not retained    |
| cron                                        | 4.4.2   | none        | parse and trigger in memory; not retained          |

croner is the closest match to the minimal scheduler I noted in the spike: zero
dependencies, MIT license, `nextRun()` and `nextRuns()`, timezone support, 5/6/7
field expressions, and overrun protection. I retain it in option C to compute the
next occurrence; it does not carry the queue.

## Decision Outcome

Chosen option: **C**. A `jobs` table and a `scheduled_tasks` table, with croner for
cron evaluation.

I made this decision with a lot of hesitation. Both pg-boss and my home-made queue
satisfied my requirements. pg-boss is a complete, MIT-licensed library, and the
second `pg` pool and the absence of application metrics for its queries were not
obstacles. The choice is not a verdict against pg-boss.

### Store the queue in PostgreSQL

The queue is a pair of tables in the application schema. The server code inserts
a job in PostgreSQL, and a worker claims it to run its handler. The database is
the only interface.

### Write the queue in the project's SQL

The queue is SQL I own: the schema, states, and functions stay in
`sqls/schema.sql` and `sqls/functions.sql`.

### Compute the cron with croner

croner stores nothing: it is an occurrence calculator, not a queue. The
`scheduled_tasks` row remains the durable state, and croner computes `next_run_at`
from the cron expression, the timezone, and the previous occurrence. A schedule
that was due while no worker was running is caught up once.

### Run the worker in a separate container

The worker runs in a separate container by default. The web process starts a
worker only with `MY_APP_WORKER_MODE=in-process`, and the same worker code serves
both cases.

### Replay an interrupted job

When I kill a worker in the middle of a job, the job stays `running` in
PostgreSQL. After the lock timeout, the next worker moves it back to pending and
replays it. A job can therefore run more than once after a crash, and handlers
must be idempotent.

### Implementation estimate

| Item                  | Estimate                          |
| :-------------------- | :-------------------------------- |
| SQL tables            | 2 (`jobs`, `scheduled_tasks`)     |
| SQL functions         | 9, including the trigger function |
| SQL code lines        | about 340                         |
| JavaScript code lines | about 450                         |

I consider that it stays modest.

I documented the implementation details (the schema, the SQL functions, etc.) in
[`docs/agents/jobs.md`](../agents/jobs.md).

### Strengths and weaknesses of the chosen solution

The chosen solution is **C. A `jobs` table and a `scheduled_tasks` table, with
croner**. I review it against four of the five criteria from the "Decision
Drivers" section. I add one objection that does not depend on any of them: the
home-made reimplementation.

**No new external service**

- Strength: the queue and the worker use PostgreSQL. I add neither Redis nor
  another service to operate.

**One database library**

- Strength: I use the existing `postgres` pool, with its `pg-metrics`, `waitForDb`,
  and `sql.end` integration. There is no second pool and no custom `db` adapter.

**One migration system and one consolidated schema**

- Strength: `postgres-shift`, `sqls/migrations/`, and `sqls/schema.sql` also manage
  the queue. I do not need to add a second migration system.

**The worker in the web process or in a separate container**

- Strength: the same worker code runs in both modes, and the web process starts
  without a worker by default.

**Reimplementing a queue**

- Weakness: the problem has been solved for a long time by mature libraries, and a
  home-made implementation adds code I must maintain. However, with OpenCode and
  the 2026 AI coding agents, I can implement the queue to match the project's exact
  needs, and quickly.
- Strength: I can adapt the queue to the project's exact needs and doctrine,
  without a feature I do not need.
- Strength: I do not need to handle possible breaking changes when a library I rely
  on upgrades.

## Pros and Cons of the Other Options

This is not a ranking. It is what I take from each option, with what convinces me
and what bothers me. pg-boss was a serious contender. If the queue grows, or if
maintaining it becomes a burden, it remains my migration path.

### A. [pg-boss](https://github.com/timgit/pg-boss) 12.40.0

**Strengths**

- I get retries, cron and RRULE scheduling, heartbeats, singleton keys, dead
  letters, and multi-instance supervision.
- The library is MIT licensed and actively maintained: 4,167 stars, 11 open
  issues, a push on 2026-11-27.
- It has no paid edition.
- It also provides a ready-made web dashboard, but I must instantiate it next to
  the project, on a dedicated virtual host.
- I can insert jobs from SQL: `pgboss.create_queue('name', '{}'::jsonb)` then
  `INSERT INTO pgboss.job (name, data)`. This also works from a trigger.

**Weaknesses**

- The `pgboss` schema and its migrations belong to the library (schema version
  48). I cannot put them in `sqls/schema.sql`, and `postgres-shift` does not
  manage them.
- The library requires `pg`. If I want to use the existing `postgres` pool, I must
  write a custom `db` adapter. The adapter must return every result set of a
  multi-statement query, as `pg` does.
- A raw SQL insert does not emit the LISTEN/NOTIFY notification that `send()`
  emits, so the worker picks the job up at the next poll. The SQL enqueue path
  uses an internal table, not a stable SQL API.

### B. [graphile-worker](https://github.com/graphile/worker) 0.18.0

**Strengths**

- The library provides a SQL-first job API: `graphile_worker.add_job()` and a
  `jobs` view. This matches my raw SQL approach.
- The library provides cron, job keys, retries with exponential backoff, and a
  `jobs` view for status.
- The core is MIT licensed and actively maintained: 2,455 stars, 47 open issues,
  a push on 2026-11-25.

**Weaknesses**

- When I kill a worker, its jobs stay locked for four hours by default. The
  configurable recovery is Worker Pro, a proprietary preset from 25 to 100 USD per
  month. For this project, the open-core model eliminates the option: I do not
  want an open-core project here.
- The schema and migrations belong to the library.
- The library requires `pg`.

## More Information

- [pg-boss](https://github.com/timgit/pg-boss) — version 12.40.0, MIT.
- [pg-boss SQL job table](https://pgboss.io/sql/job-table) — direct SQL inserts.
- [graphile-worker](https://github.com/graphile/worker) — version 0.18.0, MIT
  core.
- [Graphile Worker Pro](https://worker.graphile.org/docs/pro) — proprietary
  preset.
- [croner](https://github.com/Hexagon/croner) — version 11.0.1, MIT.
- `stephane-beads-e68` — the spike that produced this ADR.
