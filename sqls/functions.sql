-- Stored functions, reloaded on every `pnpm migrate`.
--
-- This file MUST stay idempotent. Prefer `CREATE OR REPLACE FUNCTION`. Use
-- `DROP FUNCTION IF EXISTS` only when the signature changes: a function
-- referenced by a column `DEFAULT` cannot be dropped while the default depends
-- on it.
--
-- A migration that drops or renames a table used by a function here must ship
-- the matching update of this file, otherwise the next `pnpm migrate` fails
-- loudly here.
--
-- When a route calls a function directly, put `-- Used by route: <path>` on the
-- line above its definition, one line per calling file. Internal functions
-- (trigger functions, helpers, default-value functions) carry no route comment.
--
-- `DROP FUNCTION IF EXISTS` statements emit "does not exist, skipping" NOTICEs,
-- which the pino `onnotice` hook logs at debug. Wrap them in
-- `SET LOCAL client_min_messages = warning` ... `= notice` when they would emit
-- NOTICEs. `CREATE OR REPLACE` does not emit that NOTICE.
--
-- The template below is an example. `generate_nanoid` is defined at the end of
-- this file.
--
-- SET LOCAL client_min_messages = warning;
--
-- DROP FUNCTION IF EXISTS contacts_count();
--
-- SET LOCAL client_min_messages = notice;
--
-- CREATE FUNCTION contacts_count() RETURNS bigint
-- LANGUAGE sql
-- AS $$
--     SELECT count(*) FROM contacts;
-- $$;
--
-- COMMENT ON FUNCTION contacts_count() IS 'Example function — returns the number of rows in contacts.';

-- `contacts.nanoid` uses this function as a DEFAULT, so do not DROP it.
-- `CREATE OR REPLACE` keeps the dependency intact.
CREATE OR REPLACE FUNCTION generate_nanoid(
    size INT DEFAULT 10,
    alphabet TEXT DEFAULT '0123456789abcdefghijklmnopqrstuvwxyz'
)
RETURNS TEXT
LANGUAGE plpgsql
VOLATILE
AS $$
DECLARE
    id_builder     TEXT := '';
    bytes          BYTEA;
    alphabet_index INT;
    mask           INT;
    step           INT;
BEGIN
    IF size IS NULL OR size < 1 THEN
        RAISE EXCEPTION 'size must be a positive integer';
    END IF;

    IF alphabet IS NULL OR LENGTH(alphabet) < 2 THEN
        RAISE EXCEPTION 'alphabet must contain at least two characters';
    END IF;

    mask := (2 << FLOOR(LOG(2, LENGTH(alphabet) - 1))::INT) - 1;
    step := CEIL(1.6 * mask * size / LENGTH(alphabet))::INT;

    WHILE TRUE LOOP
        bytes := gen_random_bytes(step);

        FOR i IN 0 .. step - 1 LOOP
            alphabet_index := GET_BYTE(bytes, i) & mask;

            IF alphabet_index < LENGTH(alphabet) THEN
                id_builder := id_builder || SUBSTR(alphabet, alphabet_index + 1, 1);

                IF LENGTH(id_builder) = size THEN
                    RETURN id_builder;
                END IF;
            END IF;
        END LOOP;
    END LOOP;
END;
$$;

COMMENT ON FUNCTION generate_nanoid(INT, TEXT)
    IS 'Generates a nanoid from cryptographically secure random bytes.';

CREATE OR REPLACE FUNCTION trigger_users_before_update_set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

-- Returns one contacts page and its total in a single round-trip. The page CTE
-- walks the primary key index, so `ORDER BY id LIMIT/OFFSET` stops after the
-- requested rows. The JSON aggregate orders explicitly: the array order is part
-- of the contract, not a side effect of the plan.
-- Used by route: src/routes/(private)/contacts/+page.server.js
CREATE OR REPLACE FUNCTION get_contacts_page_data(
    _limit integer,
    _offset integer
) RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH page AS (
        SELECT id, nanoid, firstname, lastname, created_at
        FROM contacts
        ORDER BY id
        LIMIT _limit
        OFFSET _offset
    ),
    total AS (
        SELECT count(*)::int AS n FROM contacts
    )
    SELECT jsonb_build_object(
        'contacts', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'nanoid', nanoid,
                'firstname', firstname,
                'lastname', lastname,
                'created_at', to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
            ) ORDER BY id)
            FROM page
        ), '[]'::jsonb),
        'total', (SELECT n FROM total)
    );
$$;

COMMENT ON FUNCTION get_contacts_page_data(INT, INT)
    IS 'Returns the contacts page (up to _limit rows from _offset) and the total row count as one JSONB document.';

-- ─────────────────────────────────────────────────────────────────────────────
-- Job queue
-- Called by src/lib/server/jobs/worker.js. The web route inserts into `jobs`
-- directly; the AFTER INSERT trigger wakes the workers.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION claim_job(_worker_id text)
RETURNS SETOF jobs
LANGUAGE sql
AS $$
    WITH next_job AS (
        SELECT id
        FROM jobs
        WHERE state = 'pending'
          AND run_at <= now()
          AND attempts < max_attempts
        ORDER BY run_at, id
        FOR UPDATE SKIP LOCKED
        LIMIT 1
    )
    UPDATE jobs
    SET state = 'running',
        attempts = attempts + 1,
        started_at = now(),
        locked_at = now(),
        locked_by = _worker_id
    FROM next_job
    WHERE jobs.id = next_job.id
    RETURNING jobs.*;
$$;

COMMENT ON FUNCTION claim_job(text)
    IS 'Claims the oldest due pending job for one worker, or returns no row.';

DROP FUNCTION IF EXISTS complete_job(bigint, text, jsonb);

CREATE OR REPLACE FUNCTION complete_job(
    _id bigint,
    _worker_id text,
    _attempts integer,
    _result jsonb DEFAULT NULL
) RETURNS boolean
LANGUAGE sql
AS $$
    WITH completed AS (
        UPDATE jobs
        SET state = 'succeeded',
            result = _result,
            finished_at = now(),
            locked_at = NULL,
            locked_by = NULL
        WHERE id = _id
          AND state = 'running'
          AND locked_by = _worker_id
          AND attempts = _attempts
        RETURNING 1
    )
    SELECT EXISTS (SELECT 1 FROM completed);
$$;

COMMENT ON FUNCTION complete_job(bigint, text, integer, jsonb)
    IS 'Marks a running job succeeded; returns false when the worker no longer owns that attempt.';

DROP FUNCTION IF EXISTS fail_job(bigint, text, text, timestamp with time zone);

CREATE OR REPLACE FUNCTION fail_job(
    _id bigint,
    _worker_id text,
    _attempts integer,
    _error text,
    _retry_at timestamp with time zone
) RETURNS text
LANGUAGE sql
AS $$
    WITH failed AS (
        UPDATE jobs
        SET state = CASE
                WHEN attempts >= max_attempts THEN 'failed'
                ELSE 'pending'
            END,
            run_at = CASE
                WHEN attempts >= max_attempts THEN run_at
                ELSE COALESCE(_retry_at, now())
            END,
            last_error = left(_error, 2000),
            started_at = CASE
                WHEN attempts >= max_attempts THEN started_at
                ELSE NULL
            END,
            locked_at = NULL,
            locked_by = NULL,
            finished_at = CASE
                WHEN attempts >= max_attempts THEN now()
                ELSE NULL
            END
        WHERE id = _id
          AND state = 'running'
          AND locked_by = _worker_id
          AND attempts = _attempts
        RETURNING state
    )
    SELECT state FROM failed;
$$;

COMMENT ON FUNCTION fail_job(bigint, text, integer, text, timestamp with time zone)
    IS 'Marks a running job failed; returns pending for a retry or failed when attempts are exhausted.';

CREATE OR REPLACE FUNCTION heartbeat_job(
    _id bigint,
    _worker_id text
) RETURNS boolean
LANGUAGE sql
AS $$
    WITH touched AS (
        UPDATE jobs
        SET locked_at = now()
        WHERE id = _id
          AND state = 'running'
          AND locked_by = _worker_id
        RETURNING 1
    )
    SELECT EXISTS (SELECT 1 FROM touched);
$$;

COMMENT ON FUNCTION heartbeat_job(bigint, text)
    IS 'Refreshes the lock of a running job; returns false when the worker no longer owns it.';

CREATE OR REPLACE FUNCTION requeue_expired_jobs(
    _locked_before timestamp with time zone
) RETURNS TABLE (id bigint, state text)
LANGUAGE sql
AS $$
    UPDATE jobs
    SET state = CASE
            WHEN attempts >= max_attempts THEN 'failed'
            ELSE 'pending'
        END,
        run_at = CASE
            WHEN attempts >= max_attempts THEN run_at
            ELSE now()
        END,
        last_error = COALESCE(last_error, 'worker lock expired'),
        started_at = CASE
            WHEN attempts >= max_attempts THEN started_at
            ELSE NULL
        END,
        locked_at = NULL,
        locked_by = NULL,
        finished_at = CASE
            WHEN attempts >= max_attempts THEN now()
            ELSE NULL
        END
    WHERE state = 'running'
      AND locked_at < _locked_before
    RETURNING jobs.id, jobs.state;
$$;

COMMENT ON FUNCTION requeue_expired_jobs(timestamp with time zone)
    IS 'Releases jobs whose heartbeat stopped; safe to run from several workers at once.';

CREATE OR REPLACE FUNCTION stop_job(_id bigint)
RETURNS text
LANGUAGE sql
AS $$
    WITH stopped AS (
        UPDATE jobs
        SET state = 'failed',
            last_error = 'stopped by an operator',
            locked_at = NULL,
            locked_by = NULL,
            finished_at = now()
        WHERE id = _id
          AND state IN ('pending', 'running')
        RETURNING state
    )
    SELECT state FROM stopped;
$$;

COMMENT ON FUNCTION stop_job(bigint)
    IS 'Stops a pending or running job and marks it failed; returns the new state, or no row when the job was already finished.';

CREATE OR REPLACE FUNCTION simulate_worker_crash(_id bigint)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
    _state text;
BEGIN
    UPDATE jobs
    SET locked_at = now() - interval '1 hour'
    WHERE id = _id
      AND state = 'running';

    SELECT state
    INTO _state
    FROM requeue_expired_jobs(now() - interval '30 minutes')
    WHERE id = _id;

    RETURN _state;
END;
$$;

COMMENT ON FUNCTION simulate_worker_crash(bigint)
    IS 'Demo helper: ages the lock of one running job past the timeout, then requeues it as a crashed worker would.';

CREATE OR REPLACE FUNCTION enqueue_due_scheduled_task(
    _name text,
    _expected_next_run_at timestamp with time zone,
    _next_run_at timestamp with time zone
) RETURNS bigint
LANGUAGE sql
AS $$
    WITH claimed AS (
        UPDATE scheduled_tasks
        SET next_run_at = _next_run_at,
            last_occurrence_at = _expected_next_run_at
        WHERE name = _name
          AND next_run_at = _expected_next_run_at
        RETURNING kind, payload, _expected_next_run_at AS run_at
    )
    INSERT INTO jobs (kind, payload, run_at)
    SELECT kind, payload, run_at FROM claimed
    RETURNING id;
$$;

COMMENT ON FUNCTION enqueue_due_scheduled_task(text, timestamp with time zone, timestamp with time zone)
    IS 'Atomically advances one schedule and enqueues its occurrence; the compare-and-swap prevents duplicates.';

CREATE OR REPLACE FUNCTION register_scheduled_task(
    _name text,
    _kind text,
    _cron text,
    _timezone text,
    _payload jsonb,
    _next_run_at timestamp with time zone
) RETURNS void
LANGUAGE sql
AS $$
    INSERT INTO scheduled_tasks (
        name,
        kind,
        cron,
        timezone,
        payload,
        next_run_at
    )
    VALUES (
        _name,
        _kind,
        _cron,
        _timezone,
        _payload,
        _next_run_at
    )
    ON CONFLICT (name) DO UPDATE
    SET kind = EXCLUDED.kind,
        cron = EXCLUDED.cron,
        timezone = EXCLUDED.timezone,
        payload = EXCLUDED.payload,
        next_run_at = CASE
            WHEN scheduled_tasks.cron IS DISTINCT FROM EXCLUDED.cron
              OR scheduled_tasks.timezone IS DISTINCT FROM EXCLUDED.timezone
            THEN EXCLUDED.next_run_at
            ELSE scheduled_tasks.next_run_at
        END
    WHERE scheduled_tasks.kind IS DISTINCT FROM EXCLUDED.kind
       OR scheduled_tasks.cron IS DISTINCT FROM EXCLUDED.cron
       OR scheduled_tasks.timezone IS DISTINCT FROM EXCLUDED.timezone
       OR scheduled_tasks.payload IS DISTINCT FROM EXCLUDED.payload;
$$;

COMMENT ON FUNCTION register_scheduled_task(text, text, text, text, jsonb, timestamp with time zone)
    IS 'Upserts a schedule from the worker definition; preserves next_run_at when the expression did not change.';

CREATE OR REPLACE FUNCTION delete_scheduled_tasks_except(_names text[])
RETURNS integer
LANGUAGE sql
AS $$
    WITH deleted AS (
        DELETE FROM scheduled_tasks
        WHERE NOT (name = ANY(_names))
        RETURNING 1
    )
    SELECT count(*)::int FROM deleted;
$$;

COMMENT ON FUNCTION delete_scheduled_tasks_except(text[])
    IS 'Removes schedules that are no longer defined in the worker; returns the number deleted.';

-- ─────────────────────────────────────────────────────────────────────────────
-- Jobs demo page
-- Used by route: src/routes/(private)/jobs-demo/+page.server.js
-- ─────────────────────────────────────────────────────────────────────────────

CREATE OR REPLACE FUNCTION get_jobs_demo_page_data(_limit integer)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH recent AS (
        SELECT
            id,
            kind,
            state,
            attempts,
            max_attempts,
            payload,
            run_at,
            started_at,
            locked_at,
            last_error,
            result,
            created_at,
            finished_at
        FROM jobs
        ORDER BY id DESC
        LIMIT _limit
    )
    SELECT jsonb_build_object(
        'now', to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'jobs', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', id,
                'kind', kind,
                'state', state,
                'attempts', attempts,
                'max_attempts', max_attempts,
                'label', payload->>'label',
                'seconds', payload->>'seconds',
                'run_at', to_char(run_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'started_at', to_char(started_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'locked_at', to_char(locked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'last_error', last_error,
                'result', result,
                'created_at', to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'finished_at', to_char(finished_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
            ) ORDER BY id DESC)
            FROM recent
        ), '[]'::jsonb)
    );
$$;

COMMENT ON FUNCTION get_jobs_demo_page_data(integer)
    IS 'Returns the jobs demo page (up to _limit recent jobs) and the server time as one JSONB document.';

CREATE OR REPLACE FUNCTION trigger_jobs_after_insert_notify()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM pg_notify('jobs_ready', '');
    RETURN NEW;
END;
$$;
