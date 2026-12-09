-- Example schema — replace with your actual consolidated schema
-- The executable path is migrations + functions.sql; this file is a reference.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- generate_nanoid() is defined in sqls/functions.sql.

CREATE DOMAIN nanoid AS TEXT
    CONSTRAINT nanoid_format CHECK (VALUE ~ '^[0-9a-z]{10}$');

COMMENT ON DOMAIN nanoid IS
    'Public identifier: 10 lowercase base36 characters, as produced by generate_nanoid(10). Not a secret and carries no ordering.';

CREATE TABLE contacts (
    id         BIGINT                   GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nanoid     nanoid                   NOT NULL UNIQUE DEFAULT generate_nanoid(10),
    firstname  TEXT                     NOT NULL,
    lastname   TEXT                     NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

CREATE TABLE users (
    id              TEXT                     NOT NULL PRIMARY KEY,
    email           TEXT                     NOT NULL UNIQUE,
    display_name    TEXT                     NOT NULL,
    password_hash   TEXT,
    oidc_issuer     TEXT,
    oidc_subject    TEXT,
    locale          TEXT,
    is_active       BOOLEAN                  NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW(),

    CONSTRAINT users_locale_check CHECK (locale IS NULL OR locale IN ('en', 'fr'))
);

COMMENT ON COLUMN users.locale IS
    'Language saved from /my/preference; NULL means no preference, so pages and emails fall back to the base locale (en).';

COMMENT ON CONSTRAINT users_locale_check ON users IS
    'Only the locales the application can render; NULL means no preference and falls back to the base locale.';

CREATE UNIQUE INDEX idx_users_oidc ON users (oidc_issuer, oidc_subject)
    WHERE oidc_issuer IS NOT NULL AND oidc_subject IS NOT NULL;

-- trigger_users_before_update_set_updated_at() is defined in sqls/functions.sql.
CREATE TRIGGER users_set_updated_at
    BEFORE UPDATE ON users
    FOR EACH ROW
    EXECUTE FUNCTION trigger_users_before_update_set_updated_at();

COMMENT ON TRIGGER users_set_updated_at ON users IS
    'Sets users.updated_at on every UPDATE so the column cannot go stale when a caller forgets it.';

CREATE TABLE sessions (
    id          TEXT                     NOT NULL PRIMARY KEY,
    user_id     TEXT                     NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    expires_at  TIMESTAMP WITH TIME ZONE NOT NULL
);

CREATE INDEX idx_sessions_user_id ON sessions (user_id);

CREATE TABLE api_tokens (
    id          TEXT                     NOT NULL PRIMARY KEY,
    user_id     TEXT                     NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name        TEXT                     NOT NULL,
    token_hash  TEXT                     NOT NULL UNIQUE,
    last_used   TIMESTAMP WITH TIME ZONE,
    expires_at  TIMESTAMP WITH TIME ZONE,
    created_at  TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_api_tokens_user_id ON api_tokens (user_id);
CREATE UNIQUE INDEX idx_api_tokens_user_id_name ON api_tokens (user_id, name);

COMMENT ON COLUMN api_tokens.last_used IS
    'Written by the bearer-token check on each authenticated API request; NULL means never used. Token validity depends on expires_at, not on this column.';

CREATE TABLE password_reset_tokens (
    id         TEXT                     NOT NULL PRIMARY KEY,
    user_id    TEXT                     NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash TEXT                     NOT NULL UNIQUE,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL,
    used       BOOLEAN                  NOT NULL DEFAULT FALSE,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_password_reset_tokens_user_id ON password_reset_tokens (user_id);

COMMENT ON COLUMN password_reset_tokens.used IS
    'Set to TRUE when the reset link is consumed; a used token no longer validates, so each link works once.';

CREATE TABLE magic_link_tokens (
    id         TEXT                     NOT NULL PRIMARY KEY,
    user_id    TEXT                     NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash TEXT                     NOT NULL UNIQUE,
    expires_at TIMESTAMP WITH TIME ZONE NOT NULL,
    used       BOOLEAN                  NOT NULL DEFAULT FALSE,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_magic_link_tokens_user_id ON magic_link_tokens (user_id);

COMMENT ON COLUMN magic_link_tokens.used IS
    'Set to TRUE when the magic link is consumed; a used token no longer validates, so each link works once.';

CREATE TABLE login_code_tokens (
    id              TEXT                     NOT NULL PRIMARY KEY,
    user_id         TEXT                     NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    code_hash       TEXT                     NOT NULL,
    expires_at      TIMESTAMP WITH TIME ZONE NOT NULL,
    used            BOOLEAN                  NOT NULL DEFAULT FALSE,
    failed_attempts INTEGER                  NOT NULL DEFAULT 0,
    created_at      TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_login_code_tokens_user_id ON login_code_tokens (user_id);

COMMENT ON TABLE login_code_tokens IS
    'Sign-in codes sent by email; only the latest row for a user is active, and a used row no longer validates.';

COMMENT ON COLUMN login_code_tokens.used IS
    'Set to TRUE when the code is consumed or replaced by a newer code; a used code no longer validates.';

COMMENT ON COLUMN login_code_tokens.failed_attempts IS
    'Wrong codes submitted for this row; the row is marked used when the count reaches 5.';

-- Anti-brute-force: records sign-in attempts (password, magic link and sign-in
-- code) so the server can throttle repeated failures per client IP and per email.
CREATE TABLE IF NOT EXISTS login_attempts (
    id           BIGINT       GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ip           TEXT         NOT NULL,
    email        TEXT         NOT NULL,
    action       TEXT         NOT NULL CHECK (action IN ('password', 'magic_link', 'login_code')),
    success      BOOLEAN      NOT NULL,
    attempted_at TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE login_attempts IS
    'Sign-in attempts behind the throttle: failures are counted per client IP and per email within the application window; a successful password or sign-in code clears the rows for that IP and email.';

CREATE INDEX IF NOT EXISTS idx_login_attempts_ip
    ON login_attempts (ip, attempted_at DESC);

CREATE INDEX IF NOT EXISTS idx_login_attempts_email
    ON login_attempts (email, attempted_at DESC);

-- Asynchronous jobs and cron schedules.
-- The executable path is the migration 00013_jobs.sql; this file is the reference.
CREATE TABLE jobs (
    id           BIGINT                   GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- Job handler name, for example 'demo.wait' or 'demo.tick'.
    kind         TEXT                     NOT NULL,
    payload      JSONB                    NOT NULL DEFAULT '{}'::jsonb,
    state        TEXT                     NOT NULL DEFAULT 'pending',
    run_at       TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT now(),
    attempts     INTEGER                  NOT NULL DEFAULT 0,
    max_attempts INTEGER                  NOT NULL DEFAULT 5,
    -- Time the current attempt was claimed; reset when the job returns to pending.
    started_at   TIMESTAMP WITH TIME ZONE,
    locked_at    TIMESTAMP WITH TIME ZONE,
    -- Worker identity, "<hostname>:<pid>:<8 hex chars>"; NULL unless running.
    locked_by    TEXT,
    last_error   TEXT,
    result       JSONB,
    created_at   TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT now(),
    finished_at  TIMESTAMP WITH TIME ZONE,

    CONSTRAINT jobs_state_check
        CHECK (state IN ('pending', 'running', 'succeeded', 'failed')),
    CONSTRAINT jobs_max_attempts_check
        CHECK (max_attempts >= 1),
    CONSTRAINT jobs_attempts_check
        CHECK (attempts >= 0 AND attempts <= max_attempts),
    CONSTRAINT jobs_lock_check
        CHECK (
            (state = 'running' AND locked_at IS NOT NULL AND locked_by IS NOT NULL)
            OR (state <> 'running' AND locked_at IS NULL AND locked_by IS NULL)
        )
);

CREATE INDEX idx_jobs_pending_run_at
    ON jobs (run_at, id)
    WHERE state = 'pending';

CREATE INDEX idx_jobs_running_locked_at
    ON jobs (locked_at)
    WHERE state = 'running';

CREATE TABLE scheduled_tasks (
    name               TEXT                     PRIMARY KEY,
    -- Job handler name, for example 'demo.tick'.
    kind               TEXT                     NOT NULL,
    cron               TEXT                     NOT NULL,
    timezone           TEXT                     NOT NULL DEFAULT 'UTC',
    payload            JSONB                    NOT NULL DEFAULT '{}'::jsonb,
    next_run_at        TIMESTAMP WITH TIME ZONE NOT NULL,
    last_occurrence_at TIMESTAMP WITH TIME ZONE,
    created_at         TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT now()
);

CREATE INDEX idx_scheduled_tasks_next_run_at
    ON scheduled_tasks (next_run_at);

COMMENT ON TABLE jobs IS
    'Queue of asynchronous jobs: one row per job, claimed with FOR UPDATE SKIP LOCKED.';
COMMENT ON COLUMN jobs.kind IS
    'Job handler name, for example demo.wait or demo.tick.';
COMMENT ON COLUMN jobs.payload IS
    'JSON input passed to the handler.';
COMMENT ON COLUMN jobs.state IS
    'pending: waiting or retrying; running: claimed; succeeded: finished; failed: attempts exhausted.';
COMMENT ON COLUMN jobs.run_at IS
    'Earliest time the job may be claimed, and the next retry time after a failure.';
COMMENT ON COLUMN jobs.attempts IS
    'Number of claims so far, incremented when a worker claims the job.';
COMMENT ON COLUMN jobs.max_attempts IS
    'Number of claims allowed, including the first run.';
COMMENT ON COLUMN jobs.started_at IS
    'Time the current attempt was claimed; reset when the job returns to pending.';
COMMENT ON COLUMN jobs.locked_at IS
    'Last heartbeat from the worker that owns the job; NULL unless state = running.';
COMMENT ON COLUMN jobs.locked_by IS
    'Worker identifier that claimed the job, formatted by the worker as "<hostname>:<pid>:<8 hex chars>"; it is an ownership token, not a process name. NULL unless state = running.';
COMMENT ON COLUMN jobs.last_error IS
    'Last failure message, truncated to 2000 characters by fail_job.';
COMMENT ON COLUMN jobs.result IS
    'JSON value returned by the handler on success.';
COMMENT ON COLUMN jobs.finished_at IS
    'Time the job reached succeeded or failed.';
COMMENT ON TABLE scheduled_tasks IS
    'Cron schedules owned by the worker; next_run_at is the compare-and-swap key that prevents duplicate occurrences.';
COMMENT ON COLUMN scheduled_tasks.next_run_at IS
    'Next occurrence to enqueue; the compare-and-swap key used by enqueue_due_scheduled_task.';
COMMENT ON COLUMN scheduled_tasks.last_occurrence_at IS
    'Scheduled occurrence that was last turned into a job, not the time the job ran.';

-- trigger_jobs_after_insert_notify() is defined in sqls/functions.sql.
CREATE TRIGGER jobs_notify_ready
AFTER INSERT ON jobs
FOR EACH ROW
EXECUTE FUNCTION trigger_jobs_after_insert_notify();

COMMENT ON TRIGGER jobs_notify_ready ON jobs IS
    'Sends pg_notify on jobs_ready so an idle worker claims the new job without waiting for the poll.';
