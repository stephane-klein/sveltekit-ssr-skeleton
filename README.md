# SvelteKit SSR Stéphane Klein skeleton

> The 2023 version of my SvelteKit SSR skeleton is archived in the [skeleton-2023](https://github.com/stephane-klein/sveltekit-ssr-skeleton/tree/skeleton-2023) branch.

In July 2026, I decided to "reboot" my SvelteKit SSR skeleton, which serves as the foundation for my web application projects.

This new skeleton is built on top of [nodejs-pg-playground](https://github.com/stephane-klein/nodejs-pg-playground).

## Tech Stack

- Runtime: Node.js 24 (ESM)
- Package manager: pnpm
- Framework: SvelteKit 3 (SSR)
- Bundler: Vite
- Adapter: @sveltejs/adapter-node
- Database: PostgreSQL 18
- SQL client: [postgres](https://github.com/porsager/postgres)
- Migrations: [postgres-shift](https://github.com/porsager/postgres-shift)
- OIDC client: native OAuth 2.0 (fetch + node:crypto, PKCE S256)
- Mail: [nodemailer](https://nodemailer.com/) over SMTP
- CSS: [UnoCSS](https://unocss.dev/) (Tailwind preset)
- i18n: [Paraglide JS](https://paraglidejs.com/) (cookie-based, no URL prefix)
- Lint / Format: ESLint + Prettier (eslint-plugin-svelte, prettier-plugin-svelte)
- Tooling: [Mise](https://mise.jdx.dev/), [Pitchfork](https://pitchfork.jdx.dev/)
- DevTools: [Svelte DevTools for Vite](https://sveltejs.github.io/vite-devtools-svelte/) in the [Vite DevTools](https://devtools.vite.dev/) dock (dev server only)
- Dev mail: [Mailpit](https://github.com/axllent/mailpit) (SMTP + web UI)
- Containers: Podman Compose
- Secret detection: [betterleaks](https://github.com/betterleaks/betterleaks)

## Included Features

- **Authentication**
  - **Password** — email and password sign-in.
  - **Magic link** — a one-time link sent by email.
  - **Sign-in code** — an optional 6-digit code in the same email (`LOGIN_CODE_ENABLED=true` to open it).
  - **OIDC** — external provider authentication (authorization code flow with PKCE).
- **Sessions and accounts** — sessions stored in PostgreSQL with a 30-day rolling expiration (following [Lucia](https://lucia-auth.com/sessions/overview) security recommendations), API tokens, password reset, login rate limiting to slow down brute-force attacks, and public signup closed by default (`SIGNUP_ENABLED=true` to open it).
- **User invitations (optional)** — quota-based invitation links, a private invitation tree, per-invitation invitation rights and an optional admin moderation step; closed by default (`INVITATIONS_ENABLED=true` to open it).
- **Consent collection (optional)** — declarative YAML consents synchronized into PostgreSQL, per-consent grace (days or connections), defaults, a first-visit consent screen, a non-blocking banner, a private-area and API gate, and an append-only consent history. The skeleton exposes `get_user_effective_consent` to consuming projects; it does not implement the feature usage.
- **API documentation** — interactive reference at `/api/reference` powered by [Scalar](https://scalar.com/)
- **OpenAPI spec** — auto-generated and served at `/api/v1/openapi.json`
- **Idempotent user provisioning (GitOps)** — admin API `PUT /api/v1/admin/users` and `PUT /api/v1/admin/users/sync` to create/update/delete users from a declared desired state, safe to re-apply in CI/CD or a reconciliation loop
- **Jobs and cron** — PostgreSQL-backed asynchronous jobs and cron schedules, enqueued from server code (no public endpoint), run by a separate worker or optionally in the web process; see [ADR 005](docs/decisions/2026-11_005-postgresql-job-queue.md)
- **Metrics** — Prometheus endpoint at `/-/metrics` via [`@prometheus-io/client`](https://github.com/prometheus/client_js)
- **SSR/CSR tech info popup** — performance popup (bottom-right, `tech info` button) showing total time, server processing, PostgreSQL queries, network roundtrip, hydration/rendering, and version info (build timestamp, GitHub commit link) for both SSR (first full page load) and CSR (client navigation). Uses `Server-Timing` header + Performance API — no extra requests.
- **Helm chart** — Kubernetes deployment with Prometheus auto-scraping (`prometheus.io/*` pod annotations) and Grafana dashboard (ConfigMap sidecar pattern)

## AI-Assisted Development

This project was developed using:

- [OpenCode](https://opencode.ai) CLI — coding assistant workflow (not vibe coding)
- Models: DeepSeek V4 Flash (OpenCode Go)

## Principles

- Monorepository and monolithic application pattern ([notes](https://notes.sklein.xyz/2025-05-06_2224/zen/))
- Raw SQL — no ORM
- Application architecture structured around the URL routes and the database schema: the file tree mirrors the URLs, each page owns its components, and the schema carries the constraints ([read the application architecture](docs/agents/application-architecture.md))
- Server-informed UI: the server sends each page the data it needs in one page-specific payload; the frontend is not a generic API client ([read the rationale](https://max.engineer/server-informed-ui))
- No layered, hexagonal or DDD architecture: the page, the SQL function and the database schema are the whole structure
- External libraries are welcome when they solve one precise problem, live in their own repository and are well documented; generic frameworks that impose an architecture are not.
- UI development follows the conventions in [sklein-utilitarian-ui-skill](https://github.com/stephane-klein/sklein-utilitarian-ui-skill)
- Trying to embrace [Radical Simplicity](https://www.radicalsimpli.city/): reducing accidental complexity, applying LEAN techniques
- Vigilance against [cargo cult](https://en.wikipedia.org/wiki/Cargo_cult)
- Following [YAGNI](https://en.wikipedia.org/wiki/You_aren%27t_gonna_need_it)

## Prerequisite

Install [mise](https://mise.jdx.dev/getting-started.html) — it will handle installing Node.js, pnpm and Pitchfork for you.

## Getting Started

The dev-stack services run under [Pitchfork](https://pitchfork.jdx.dev/): one command starts PostgreSQL, Mailpit, the migrations, the seed and the dev server, in dependency order and in the background. Safe to rerun.

```bash
$ mise install                # install Node.js, pnpm and Pitchfork via mise
$ pnpm install
$ pitchfork start webapp      # start postgres and mailpit,
                              # run migrate and seed,
                              # then the dev server
$ pitchfork logs webapp --tail
```

Open http://localhost:5173 in your browser.

The dev server also exposes the Svelte DevTools. Open the floating Vite DevTools handle in the page, then **Svelte tools**. The first visit asks for a one-time code printed by `pitchfork logs webapp`.

Default user (see [`./sqls/seeds/00002_users.sql`](./sqls/seeds/00002_users.sql)):

- email: `alice@example.com`
- password: `password123`
- API token `demo`: `REPLACE_ME_ALICE_API_TOKEN_32_CHARS_MIN`

### Testing the built version of the webapp locally

```sh
$ pitchfork start preview
```

Open http://localhost:4173 in your browser.

Default user (see [`./sqls/seeds/00002_users.sql`](./sqls/seeds/00002_users.sql)):

- email: alice@example.com
- password: password123
- API token `demo`: `REPLACE_ME_ALICE_API_TOKEN_32_CHARS_MIN`

### Pitchfork basics

```bash
$ pitchfork list                    # what is running, what is available
$ pitchfork status webapp           # pid, port, proxy URL
$ pitchfork start --force webapp    # restart after a config change
$ pitchfork stop --local            # stop this project's daemons (PostgreSQL volume preserved)
```

To exercise the OIDC login flow, start the Authelia test stack first, then restart the webapp so it picks up the `AUTHELIA_*` variables:

```bash
$ pitchfork start authelia            # optional OIDC provider (authelia-test-env/)
$ pitchfork start --force webapp      # start, or restart if already running
$ reload                              # load AUTHELIA_* into the current shell
```

The webapp daemon picks up `AUTHELIA_*` automatically (pitchfork runs it through `mise x`); `reload` is only needed for your current shell.

### Other commands

```bash
$ mise run sync-users         # create users (see ./api-payloads-examples/users-sync.json)
$ mise run preview-prod-build # build and run production server on http://localhost:3000
$ pnpm worker                 # run the job worker in a separate process
```

### Stopping and cleaning up

```bash
$ pitchfork stop --local      # stop the daemons (PostgreSQL volume preserved)
$ mise run teardown           # stop the daemons, remove containers and volumes (destructive, deletes PostgreSQL data)
```

### Accessing test emails

Mailpit captures all emails sent by the application (SMTP on `127.0.0.1:1025`). The `mailpit` daemon is published by the Pitchfork proxy: run `pitchfork proxy status` to get its URL, `https://mailpit.<project>.<proxy-tld>`.

### Sending a test email

```bash
$ mise run send-test-mail
```

This sends an email to the address configured in `TEST_EMAIL_TO` (`john.doe@example.com` by default). Open the Mailpit web UI (see above) to view it.

## Authentication

### Creating a user

```bash
$ pnpm add-user \
  --email=john.doe@example.com \
  --password=yourpassword \
  --display-name="John Doe" \
  --oidc-issuer=https://127.0.0.1:9091 \
  --oidc-subject=johndoe

# Read password from stdin
$ echo "yourpassword" | pnpm add-user --email=user@example.com --password-stdin

# Password and OIDC are both optional: users without either credential sign in
# via the magic link or set a password through the reset flow
$ pnpm add-user --email=jean@example.com --display-name="Jean Dupond"
```

### Creating a user via REST API

Set the `MY_APP_ADMIN_TOKEN` environment variable, then use the admin API:

```bash
$ curl -s -X POST -H "Authorization: Bearer ${MY_APP_ADMIN_TOKEN}" \
    -H "Content-Type: application/json" \
    -d '{"email":"api-user@example.com","display_name":"API User","password":"password"}' \
    http://localhost:5173/api/v1/admin/users | jq
```

### Provisioning users idempotently (DevOps / GitOps)

The admin API exposes two idempotent operations that let a DevOps / GitOps workflow reconcile the set of users with a declared desired state:

- `PUT /api/v1/admin/users` — upsert a single user by `email` (create if absent, fully replace otherwise, `200` either way).
- `PUT /api/v1/admin/users/sync` — create/update/delete several users in one atomic transaction. Body: `{ "upsert": [...], "delete": [{ "email" }] }`. Deleting a non-existent email is a no-op. Response: `{ created, updated, deleted, lineages, tokens, raw_tokens, users }`.

The workflow is declarative: a configuration file (your GitOps source of truth) declares the desired users, and a runner applies it to the instance. Because the operations are idempotent, re-applying the same payload leaves the final state stable and returns no error — so it is safe to run repeatedly, in any order, and from a CI/CD pipeline or a reconciliation loop, not just interactively.

A ready-to-use example payload lives in [`api-payloads-examples/users-sync.json`](./api-payloads-examples/users-sync.json). Run it with the `sync-users` mise task (dev server on http://localhost:5173 and `MY_APP_ADMIN_TOKEN` set):

```bash
$ mise run sync-users
```

or call the API directly:

```bash
$ curl -fsS -X PUT -H "Authorization: Bearer ${MY_APP_ADMIN_TOKEN}" \
    -H "Content-Type: application/json" \
    --data @api-payloads-examples/users-sync.json \
    http://localhost:5173/api/v1/admin/users/sync | jq
```

The first apply reports `created: 2`; editing `display_name` in the file and re-applying reports `updated: 2`; moving an existing email into `delete` reports `deleted: 1`. Re-applying the same payload is idempotent — the resulting state is stable.

Each `upsert` item can also declare its API tokens, so user creation and token provisioning happen in the same atomic request:

```json
{
  "upsert": [
    {
      "email": "alice@example.com",
      "display_name": "Alice Admin",
      "tokens": {
        "upsert": [{ "name": "demo", "token": "REPLACE_ME_ALICE_API_TOKEN_32_CHARS_MIN" }],
        "delete": ["old-token"]
      }
    }
  ]
}
```

A token declaration with an explicit `token` sets its value; re-applying the same value is a no-op. A declaration without `token` creates the token with a generated value and returns it once in `data.raw_tokens`. Tokens are matched by name, unique per user, and are reconciled rather than fully replaced: removing a declaration does not delete the token, so use `tokens.delete` to prune it. The API stores only the SHA-256 hash. See the [Helm chart README](./helm/my-app/README.md#managing-api-tokens-in-the-same-payload) for the full semantics, including rotation and expiration.

### Declaring roles and invitation lineage

Each `upsert` item also accepts the role fields:

```json
{
  "email": "alice@example.com",
  "display_name": "Alice Admin",
  "is_admin": true,
  "is_active": true,
  "invitation_quota": -1
}
```

`is_admin` is the moderator role. It grants access to `/admin/invitations` and `/admin/users`. `invitation_quota` uses the same scale as the database: `-1` unlimited, `0` forbidden, `N > 0` N active invitations.

An omitted role field keeps the stored value when the user already exists. It takes the column default when the user is created. A payload that declares only identities therefore never removes a right granted out of band. Declare `false` or `0` explicitly to take a right back. Use `is_active: false` to close an account without deleting it.

`invited_by_email` records who invited an account:

```json
{
  "email": "jean@example.com",
  "display_name": "Jean Dupond",
  "invited_by_email": "alice@example.com"
}
```

The inviter must exist, or be another item of the same payload. The sync writes an already-accepted invitation row, so the private invitation tree on `/invitations` shows the link. The invited account then counts in the inviter's active invitations, as any accepted invitation does.

The lineage is recorded once. Re-applying the same value is a no-op. A different inviter than the recorded one returns `409`; a historical link is not rewritten by a configuration file. The sync also returns `422` for a self-invitation, for an inviter deleted in the same batch, and for a cycle. Imported rows have no first or last name, so the invitation page shows the account display name, then the email.

Deleting an inviter removes the invitations they sent, and their invitees become roots. Deleting an invitee leaves the invitation row in place; it is kept as history and still counts in the inviter's active invitations.

Single-user upsert, e.g. create or update `john.doe@example.com`:

```bash
$ curl -s -X PUT -H "Authorization: Bearer ${MY_APP_ADMIN_TOKEN}" \
    -H "Content-Type: application/json" \
    -d '{"email":"john.doe@example.com","display_name":"John Doe","password":"password123"}' \
    http://localhost:5173/api/v1/admin/users | jq
```

### Session flow

Users authenticate via the web UI at `/login`. Sessions are stored in PostgreSQL with rolling expiration (30 days, refreshed when more than 50% elapsed).

### Signup

Public signup is closed by default. The `/signup` page shows a message and the "Create account" links are hidden. Set `SIGNUP_ENABLED=true` to open it. A new account opens a session and lands on `/consent/welcome` before the dashboard when the consent feature is configured. The screen stays mandatory until the account completes it.

Local development enables signup through `.envrc`, which mise and direnv load. The Helm chart exposes `signup.enabled`, which defaults to `false`.

When signup is closed, you can create accounts with the admin API (`PUT /api/v1/admin/users`, see [Creating a user via REST API](#creating-a-user-via-rest-api)) or the `pnpm add-user` CLI.

### Invitations

Invitations are off by default. Set `INVITATIONS_ENABLED=true` to open `/invitations` and to accept invitation links. The local `.envrc` and the deployment playground enable them.

Each user has `users.invitation_quota`: `-1` allows an unlimited number of active invitations, `0` forbids invitations, and `N > 0` allows `N` active invitations. An invitation is active while it is awaiting moderation, pending or accepted. An expired, rejected or revoked invitation frees its slot.

The page is available only to users whose `invitation_quota` is not `0`. Open `/invitations` to create an invitation. The form takes a first name, a last name, an optional email, an optional phone, and the language of the invited account. The phone number is stored for information only; no SMS is sent. The inviter also chooses the invitation rights of the invited person: none, a limited number, or unlimited. The granted number cannot exceed the inviter's own quota. The invitation email uses the chosen language, and the accepted account starts in it. The link is valid for 15 days. When the form has an email, the inviter can send the link by email; the link can also be copied from the page or from the invitations list.

Each card shows the dates of the invitation emails sent; a resend adds another date.

The page lists every invitation with its status (`awaiting_moderation`, `pending`, `accepted`, `expired`, `rejected`, `revoked`) and shows the private invitation tree: the inviter, the current account, and all descendants. Siblings are never shown.

The invited person opens the link at `/invitations/accept/<token>`. The page opens in the invitation language. The form has a preferred language field, preset to that language; the chosen language is saved in the new account's preferences. The email comes from the invitation, or the person enters it when the invitation has none. The password is optional: without a password, the person signs in with a magic link sent by email. Accepting an invitation works even when `SIGNUP_ENABLED=false`. After acceptance, the account opens a session and lands on `/consent/welcome` before the dashboard when the consent feature is configured. The screen stays mandatory until the account completes it.

Manage invitation rights:

```bash
$ pnpm add-user --email=user@example.com --invitation-quota=unlimited
$ pnpm set-invitation-quota --email=user@example.com --quota=5
$ pnpm set-invitation-quota --email=user@example.com --quota=0
```

The admin API also accepts `invitation_quota` in `PATCH /api/v1/admin/users/{id}` (`-1` means unlimited). The user upsert (`PUT`) and the bulk sync do not change the quota, so a GitOps reconciliation cannot reset it by accident.

A moderator (`users.is_admin = true`) can change another user's quota on `/admin/users`. The page shows the current quota and the number of active invitations. A moderator cannot change their own quota: use the CLI or the admin API instead. Lowering a quota below the number of active invitations does not revoke the active invitations; it blocks new invitations until the count drops.

When `INVITATIONS_ENABLED` is off, `/invitations` and `/invitations/accept/<token>` return 404. Existing rows and rights remain in the database.

### Invitation moderation

Set `INVITATIONS_MODERATION_ENABLED=true` to make new invitations wait for an administrator. A waiting invitation does not work until it is approved. The link is then valid for 15 days. The waiting invitation must be approved within 15 days of its creation.

The admin opens `/admin/invitations`. The account needs `users.is_admin = true`. Set it with `PATCH /api/v1/admin/users/{id}` and `"is_admin": true`, with `pnpm add-user --admin`, or use the demo seed (Alice).

An invitation created by an administrator does not wait for approval. Its link works immediately, and the invitation email is sent at once when the creator asked for it. The administrator creates the invitation on `/invitations`, and `create_invitation` approves it at creation.

The approval sends the invitation email when the inviter requested it, then notifies the creator. The queue can also be handled through `GET /api/v1/admin/invitations`, `POST /api/v1/admin/invitations/{id}/approve` and `POST /api/v1/admin/invitations/{id}/reject`.

The inviter can add an optional message to the moderator. It is visible only in the moderation queue and the admin notification email. It never appears in the invitation email, the acceptance page or the inviter's own cards.

Set `MY_APP_ADMIN_EMAIL` to receive an email when a new invitation enters the queue. The value is optional; the admin page still lists the queue.

Set `MY_APP_ADMIN_DISPLAY_NAME` and `MY_APP_ADMIN_EMAIL` to show the administrator name and email in parentheses on the `/privacy` page. Both values are optional; a missing value is omitted from the text.

### Consent collection

The consent declarations are stored in PostgreSQL. A YAML file remains the GitOps input: the first boot synchronizes it into `consent_config_versions`, and `pnpm consent:sync` applies later changes without a restart. Set `MY_APP_CONSENT_CONFIG` to its path; the local `.envrc` points to [`config/consent.example.yaml`](config/consent.example.yaml). If the variable is unset and the database has no configuration, the feature is off. If the file is invalid, the server refuses to start.

Check a file before a deployment:

```bash
$ pnpm consent:validate config/consent.example.yaml
```

Upload a change to a running application:

```bash
$ pnpm consent:sync --file=config/consent.example.yaml --url=https://app.example.com
```

The command uses `MY_APP_ADMIN_TOKEN` by default. The server validates the YAML, merges the per-consent availability date and stores a new configuration version; every instance reloads through `pg_notify`.

A consent is a boolean or a single choice. It can be required immediately, required with a grace (`grace: { days: 7 }` or `{ connections: 5 }`) and a `default`, or optional. While pending, the default applies and the private layout shows a banner; at the threshold, the next private request shows the wall. The banner's "Later" hides it for `banner_snooze_minutes`. A refusal of a required boolean with `refusal_blocks` destroys the session.

A new account from signup or invitation acceptance lands on `/consent/welcome`. The page requires an answer to every required consent, even one still pending because of its grace; optional consents may stay unanswered. The page then goes to `/dashboard`. The site keeps the account on that screen until it is completed. Existing accounts and accounts created by the admin API, the CLI or the seed are marked complete, so they keep their normal navigation.

Only `version` asks for a new answer. The content fingerprint and the configuration revision are stored with the answer for the audit; a content change without a version bump keeps the old answers valid, by design. Keep the `id` stable when the wording changes.

`consent_answers`, `user_activity` and `consent_activity` store the proof and the minimal state: one last-activity row per user and one connection counter per current consent version. A connection is a visit after `connection_gap_hours` (2h by default) without authenticated activity, measured on `user_activity.last_seen_at`.

The `access_visibility` consent drives the activity audit. The administrator sees site usage, visit durations and presence time ranges on `/admin/activity` and per account on `/admin/users/[id]/activity`. Each user sees the same data and the list of administrator consultations on `/my/activity`. The consent has three optional levels: `precise` (visits and 15-minute presence slots), `daily` (active days and visit count) and `none` (nothing recorded). The effective value decides what is written at capture time. There is no page-level detail and no automatic purge for now; data is kept until account deletion, a lower level or a withdrawal. See [`docs/agents/activity.md`](docs/agents/activity.md).

A consuming project can still call `get_user_effective_consent(_user_id, _consent_id, _locale)` and apply the value in its own stored function or job.

Helm: `consent.enabled`, `consent.config` (inline YAML) or `consent.existingConfigMap`. The chart mounts the file at `/etc/my-app/consent.yaml`; after the first deploy, apply changes with `pnpm consent:sync`.

### Sign-in code

When `LOGIN_CODE_ENABLED=true`, the sign-in email also contains a 6-digit code. The user can click the magic link or type the code. The code helps when the email is opened on another device, and when a mail scanner opens the magic link first.

The code expires after 10 minutes. Only the latest code for an account is valid: requesting a new email invalidates the previous code. After 5 wrong attempts, the code is invalidated. The login throttle also counts wrong codes with `login_attempts.action = 'login_code'`.

Local development enables the code through `.envrc`. The Helm chart exposes `loginCode.enabled`, which defaults to `false`.

### Login rate limiting

Sign-in attempts (password, magic link and sign-in code) are recorded in the `login_attempts` table. Repeated failures are throttled per client IP and per email: once the threshold is reached within a sliding window, further attempts on the `/login` page are rejected with a `429` until the window slides. A successful password or code sign-in clears the recorded attempts for that IP and email.

Two environment variables tune the behavior:

- `LOGIN_MAX_ATTEMPTS` — failed attempts allowed before throttling (default `5`)
- `LOGIN_WINDOW_MS` — sliding window in milliseconds (default `900000`, i.e. 15 minutes)

When the application runs behind a reverse proxy (Caddy, an ingress, …), adapter-node must be told which header carries the real client IP, otherwise every request appears to come from the proxy and a single IP throttle would lock out all users. Set `ADDRESS_HEADER=x-forwarded-for` (the proxy must append `X-Forwarded-For`; Caddy and common ingresses do this by default). This is already configured in `deployment-playground/compose.yml` and the Helm chart.

### API tokens

Generate tokens from the web UI at `/my/tokens` or via CLI:

```bash
$ pnpm create-api-token --email=user@example.com --name="CI/CD deploy" --expires-in-days=90
```

Pass `--expires-in-days` (or fill the expiration field in the UI) to make a token expire; omit it for a token that never expires. Tokens are SHA-256 hashed before storage — the raw value is shown only once at creation. Expired tokens are rejected during authentication but remain listed and revocable.

```bash
$ curl -H "Authorization: Bearer <token>" https://your-app.example.com/api/v1/contacts
```

### Password reset

Users can reset their password via `/reset-password`. A time-limited token (30 minutes) is generated and stored in the database. The token is presented via query parameter to `/change-password`.

Reset links, like magic-login links, invitation links and the OIDC callback URL, are built from `MY_APP_ORIGIN`. The variable is unset in local development, where the origin defaults to `http://localhost:5173`; export it when the dev server runs on another port.

### OpenID Connect

Authentication via an external OIDC provider (like [Authelia](https://www.authelia.com/)) implemented with native `fetch` and `node:crypto` (authorization code flow with PKCE S256).

Create a user linked to an OIDC identity:

```bash
$ pnpm add-user \
    --email=user@example.com \
    --display-name="User" \
    --oidc-issuer=https://your-authelia.example.com \
    --oidc-subject=username
```

On the login page, click **Sign in with Authelia** to authenticate via the external OIDC provider. A local test environment is available in [`authelia-test-env/`](./authelia-test-env/).

### API documentation

An interactive API reference is available at [`/api/reference`](/api/reference), powered by [Scalar](https://scalar.com/). It reads the OpenAPI 3.0 spec served at `/api/v1/openapi.json`.

```bash
$ curl http://localhost:5173/api/v1/openapi.json
```

## REST API

### Authentication

API endpoints accept both session cookies and `Authorization: Bearer <token>` headers.

### Endpoints

| Méthode  | Route                       | Description                                            |
| :------- | :-------------------------- | :----------------------------------------------------- |
| `GET`    | `/api/v1/contacts/`         | List contacts                                          |
| `POST`   | `/api/v1/contacts/`         | Create a contact (`firstname` and `lastname` required) |
| `GET`    | `/api/v1/contacts/:nanoid/` | Get a contact                                          |
| `PATCH`  | `/api/v1/contacts/:nanoid/` | Update a contact (partial)                             |
| `DELETE` | `/api/v1/contacts/:nanoid/` | Delete a contact                                       |

`PATCH` accepts a partial body. A field that is present must be a non-empty string; `null` is rejected.

These endpoints are an example of a public API. The application's own pages do not consume them: the contacts page reads its data through the `get_contacts_page_data` stored function.

```bash
$ curl -H "Authorization: Bearer <token>" http://localhost:5173/api/v1/contacts/
$ curl -X POST -H "Authorization: Bearer <token>" \
    -H "Content-Type: application/json" \
    -d '{"firstname":"Alice","lastname":"Martin"}' \
    http://localhost:5173/api/v1/contacts/
```

## Jobs and cron

The queue is stored in PostgreSQL. The architecture decision is in [ADR 005](docs/decisions/2026-11_005-postgresql-job-queue.md); the operational reference is [`docs/agents/jobs.md`](docs/agents/jobs.md).

The web process starts no worker by default. The nominal mode is a separate process or container: `pnpm worker` in development, and the image's `worker` command (`entrypoint.sh worker`) in production. Set `MY_APP_WORKER_MODE=in-process` to start the same worker inside the web process.

The heartbeat and lock timeout are configurable with `MY_APP_JOB_HEARTBEAT_SECONDS` and `MY_APP_JOB_LOCK_TIMEOUT_SECONDS`. The default schedule `demo.tick` runs every minute; `demo.wait` sleeps for the number of seconds in its payload.

`/jobs-demo` is a private demo page. It starts a 30-second `demo.process` job, lists the latest jobs, and offers buttons to stop a job or simulate a worker crash. It exists to try the queue; remove it when the project has its own job screens.

There is no REST endpoint for jobs or schedules. Call `enqueueJob` from the server code that owns the action, or insert into `jobs` from SQL. Read a job's state with SQL, as shown in [`docs/agents/jobs.md`](docs/agents/jobs.md).

```js
import { enqueueJob } from "#lib/server/jobs/enqueue.js";

await enqueueJob("demo.wait", { seconds: 5 });
```

## Deployment Playground

The [`deployment-playground/`](./deployment-playground/) directory contains a local playground for testing the application in a production-like environment.

## Local monitoring stack (VictoriaMetrics + Grafana)

[`victoriametrics-grafana-test-dev/`](./victoriametrics-grafana-test-dev/) contains a Podman Compose stack to test the metrics locally: VictoriaMetrics scrapes `/-/metrics` and Grafana shows the result through provisioned dashboards (the same ones the Helm chart ships).

```bash
$ pitchfork start grafana     # VictoriaMetrics + Grafana
```

Go to grafana: <http://localhost:3001> — `admin` / `admin123`

Everything else (scrape jobs, dashboards, teardown) is in [`./victoriametrics-grafana-test-dev/README.md`](./victoriametrics-grafana-test-dev/).

## Build and push container image

```bash
$ mise run build-image
$ mise run login-ghcr
$ mise run push-image
```

Alternatively, build and push via a GitHub Action workflow (manual trigger) instead of a local Podman build:

```bash
$ mise run ci-build-push-image            # on the current branch
$ mise run ci-build-push-image main       # on a specific ref
```

This runs the `build-push-image.yml` workflow through `gh workflow run`. The workflow requires a `GHCR_PAT` secret (a PAT with `write:packages`) and a `GHCR_USERNAME` variable to be set in the repository settings.

## Publish Helm chart

Helm chart source code is in: [`./helm/`](./helm/)

```bash
$ mise run login-ghcr-helm    # one-time: authenticate Helm with GHCR
$ mise run publish-chart      # package and push to oci://ghcr.io/stephane-klein/charts
```

The chart is published at `oci://ghcr.io/stephane-klein/charts/my-app`.

## Contribution

### Secret detection with betterleaks

[Betterleaks](https://github.com/betterleaks/betterleaks) scans for secrets before they reach the remote repository.

- **`git commit`** — the `git-hooks/pre-commit` hook checks staged files.

Configuration is in `.betterleaks.toml` for local scans and in `.betterleaks-image.toml` for the container image scan.

**One-time setup after clone:**

```bash
$ mise install
$ mise run setup-git-hooks
```

**Manual scan** (outside of hooks):

```bash
$ mise run betterleaks-scan        # full project scan
$ mise run betterleaks-check-push  # pre-push scan
```
