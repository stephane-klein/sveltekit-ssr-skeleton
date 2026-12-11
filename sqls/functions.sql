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
-- User invitations
-- ─────────────────────────────────────────────────────────────────────────────

-- The status order is the contract: revoked and rejected win, then accepted,
-- then expiry, then moderation, then pending. The page, the quota count and
-- the acceptance all read this function. The three-argument version is dropped
-- with CASCADE because the functions below depend on it; they are recreated in
-- the same transaction.
SET LOCAL client_min_messages = warning;

DROP FUNCTION IF EXISTS invitation_status(timestamp with time zone, timestamp with time zone, timestamp with time zone) CASCADE;

SET LOCAL client_min_messages = notice;

CREATE OR REPLACE FUNCTION invitation_status(
    _accepted_at timestamp with time zone,
    _revoked_at timestamp with time zone,
    _rejected_at timestamp with time zone,
    _approved_at timestamp with time zone,
    _expires_at timestamp with time zone,
    _moderation_expires_at timestamp with time zone
) RETURNS text
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    SELECT CASE
        WHEN _revoked_at IS NOT NULL THEN 'revoked'
        WHEN _rejected_at IS NOT NULL THEN 'rejected'
        WHEN _accepted_at IS NOT NULL THEN 'accepted'
        WHEN _approved_at IS NULL THEN
            CASE
                WHEN _moderation_expires_at IS NULL OR _moderation_expires_at <= now() THEN 'expired'
                ELSE 'awaiting_moderation'
            END
        WHEN _expires_at <= now() THEN 'expired'
        ELSE 'pending'
    END;
$$;

COMMENT ON FUNCTION invitation_status(timestamp with time zone, timestamp with time zone, timestamp with time zone, timestamp with time zone, timestamp with time zone, timestamp with time zone)
    IS 'Returns revoked, rejected, accepted, expired, awaiting_moderation or pending for one invitation; the order is the contract used by the quota count.';

-- Returns the private invitations page: the inviter quota, the invitations
-- created by the user, and the flat nodes of the user's private branch. The
-- branch starts at the parent (displayed only as a label) and recurses from
-- the current user. A sibling of the current user is never returned.
-- Used by route: src/routes/(private)/invitations/+page.server.js
CREATE OR REPLACE FUNCTION get_invitations_page_data(_user_id text)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH RECURSIVE
    me AS (
        SELECT id, display_name, invitation_quota
        FROM users
        WHERE id = _user_id
    ),
    active_counts AS (
        SELECT inviter_user_id, count(*)::int AS used
        FROM invitations
        WHERE invitation_status(
            accepted_at,
            revoked_at,
            rejected_at,
            approved_at,
            expires_at,
            moderation_expires_at
        ) IN ('awaiting_moderation', 'pending', 'accepted')
        GROUP BY inviter_user_id
    ),
    email_send_history AS (
        SELECT invitation_id,
               jsonb_agg(
                   to_char(sent_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
                   ORDER BY sent_at DESC
               ) AS sent_at_list
        FROM invitation_email_sends
        GROUP BY invitation_id
    ),
    parent AS (
        SELECT i.inviter_user_id AS id, u.display_name, u.invitation_quota
        FROM invitations i
        JOIN users u ON u.id = i.inviter_user_id
        WHERE i.accepted_user_id = _user_id
        LIMIT 1
    ),
    invitations_list AS (
        SELECT
            i.id,
            i.firstname,
            i.lastname,
            i.email,
            i.phone,
            i.locale,
            i.token,
            i.granted_invitation_quota,
            i.email_requested,
            i.created_at,
            i.expires_at,
            i.approved_at,
            i.rejected_at,
            i.moderation_expires_at,
            i.moderation_note,
            i.inviter_notified_at,
            i.accepted_at,
            i.accepted_user_id,
            i.revoked_at,
            invitation_status(
                i.accepted_at,
                i.revoked_at,
                i.rejected_at,
                i.approved_at,
                i.expires_at,
                i.moderation_expires_at
            ) AS status,
            accepted_user.display_name AS accepted_display_name,
            accepted_user.locale AS accepted_user_locale,
            accepted_user.invitation_quota AS accepted_user_quota,
            moderator.display_name AS moderator_display_name,
            COALESCE(ac.used, 0) AS accepted_user_used,
            es.sent_at_list AS email_sends
        FROM invitations i
        LEFT JOIN users accepted_user ON accepted_user.id = i.accepted_user_id
        LEFT JOIN users moderator ON moderator.id = i.moderated_by_user_id
        LEFT JOIN active_counts ac ON ac.inviter_user_id = i.accepted_user_id
        LEFT JOIN email_send_history es ON es.invitation_id = i.id
        WHERE i.inviter_user_id = _user_id
    ),
    seeds AS (
        SELECT
            'user:' || parent.id AS node_key,
            NULL::text AS parent_key,
            'parent'::text AS kind,
            parent.display_name AS label,
            NULL::text AS status,
            NULL::text AS user_id,
            NULL::timestamptz AS invited_at,
            parent.invitation_quota AS quota,
            COALESCE(ac.used, 0) AS used,
            CASE
                WHEN parent.invitation_quota = -1 THEN NULL
                ELSE GREATEST(parent.invitation_quota - COALESCE(ac.used, 0), 0)
            END AS remaining,
            parent.invitation_quota = -1 AS unlimited,
            ARRAY['0']::text[] AS path
        FROM parent
        LEFT JOIN active_counts ac ON ac.inviter_user_id = parent.id
        UNION ALL
        SELECT
            'user:' || me.id,
            CASE WHEN parent.id IS NULL THEN NULL ELSE 'user:' || parent.id END,
            'me',
            me.display_name,
            NULL::text,
            me.id,
            NULL::timestamptz,
            me.invitation_quota,
            COALESCE(ac.used, 0),
            CASE
                WHEN me.invitation_quota = -1 THEN NULL
                ELSE GREATEST(me.invitation_quota - COALESCE(ac.used, 0), 0)
            END,
            me.invitation_quota = -1,
            CASE WHEN parent.id IS NULL THEN ARRAY['1']::text[] ELSE ARRAY['0', '1']::text[] END
        FROM me
        LEFT JOIN parent ON TRUE
        LEFT JOIN active_counts ac ON ac.inviter_user_id = me.id
    ),
    tree AS (
        SELECT * FROM seeds
        UNION ALL
        SELECT
            child.node_key,
            child.parent_key,
            child.kind,
            child.label,
            child.status,
            child.user_id,
            child.invited_at,
            child.quota,
            child.used,
            child.remaining,
            child.unlimited,
            t.path || child.sort_key
        FROM tree t
        CROSS JOIN LATERAL (
            SELECT
                CASE
                    WHEN i.accepted_user_id IS NOT NULL THEN 'user:' || i.accepted_user_id
                    ELSE 'invitation:' || i.id
                END AS node_key,
                t.node_key AS parent_key,
                CASE
                    WHEN i.accepted_user_id IS NOT NULL THEN 'user'
                    ELSE 'invitation'
                END AS kind,
                CASE
                    WHEN i.accepted_user_id IS NOT NULL THEN accepted_user.display_name
                    ELSE COALESCE(NULLIF(concat_ws(' ', i.firstname, i.lastname), ''), i.email)
                END AS label,
                CASE
                    WHEN i.accepted_user_id IS NOT NULL THEN NULL
                    ELSE invitation_status(
                        i.accepted_at,
                        i.revoked_at,
                        i.rejected_at,
                        i.approved_at,
                        i.expires_at,
                        i.moderation_expires_at
                    )
                END AS status,
                i.accepted_user_id AS user_id,
                i.created_at AS invited_at,
                CASE
                    WHEN i.accepted_user_id IS NOT NULL THEN accepted_user.invitation_quota
                    ELSE i.granted_invitation_quota
                END AS quota,
                CASE
                    WHEN i.accepted_user_id IS NOT NULL THEN COALESCE(ac.used, 0)
                    ELSE NULL
                END AS used,
                CASE
                    WHEN i.accepted_user_id IS NULL THEN NULL
                    WHEN accepted_user.invitation_quota = -1 THEN NULL
                    ELSE GREATEST(accepted_user.invitation_quota - COALESCE(ac.used, 0), 0)
                END AS remaining,
                CASE
                    WHEN i.accepted_user_id IS NOT NULL THEN accepted_user.invitation_quota = -1
                    ELSE i.granted_invitation_quota = -1
                END AS unlimited,
                ARRAY[
                    to_char(i.created_at AT TIME ZONE 'UTC', 'YYYYMMDDHH24MISSUS'),
                    lpad(i.id::text, 20, '0')
                ]::text[] AS sort_key
            FROM invitations i
            LEFT JOIN users accepted_user ON accepted_user.id = i.accepted_user_id
            LEFT JOIN active_counts ac ON ac.inviter_user_id = i.accepted_user_id
            WHERE i.inviter_user_id = t.user_id
        ) child
    )
    CYCLE node_key SET is_cycle USING cycle_path
    SELECT jsonb_build_object(
        'me', (
            SELECT jsonb_build_object(
                'id', me.id,
                'display_name', me.display_name,
                'quota', me.invitation_quota,
                'used', COALESCE(ac.used, 0),
                'remaining', CASE
                    WHEN me.invitation_quota = -1 THEN NULL
                    ELSE GREATEST(me.invitation_quota - COALESCE(ac.used, 0), 0)
                END,
                'unlimited', me.invitation_quota = -1
            )
            FROM me
            LEFT JOIN active_counts ac ON ac.inviter_user_id = me.id
        ),
        'parent', (
            SELECT jsonb_build_object('id', parent.id, 'display_name', parent.display_name)
            FROM parent
        ),
        'invitations', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', i.id,
                'firstname', i.firstname,
                'lastname', i.lastname,
                'email', i.email,
                'phone', i.phone,
                'locale', i.locale,
                'token', i.token,
                'granted_invitation_quota', i.granted_invitation_quota,
                'email_requested', i.email_requested,
                'status', i.status,
                'created_at', to_char(i.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'expires_at', to_char(i.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'approved_at', to_char(i.approved_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'rejected_at', to_char(i.rejected_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'moderation_expires_at', to_char(i.moderation_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'moderation_note', i.moderation_note,
                'inviter_notified_at', to_char(i.inviter_notified_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'accepted_at', to_char(i.accepted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'revoked_at', to_char(i.revoked_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'accepted_display_name', i.accepted_display_name,
                'moderator_display_name', i.moderator_display_name,
                'email_sends', COALESCE(i.email_sends, '[]'::jsonb),
                'accepted_user', CASE
                    WHEN i.accepted_user_id IS NULL THEN NULL
                    ELSE jsonb_build_object(
                        'locale', i.accepted_user_locale,
                        'quota', i.accepted_user_quota,
                        'used', i.accepted_user_used,
                        'remaining', CASE
                            WHEN i.accepted_user_quota = -1 THEN NULL
                            ELSE GREATEST(i.accepted_user_quota - i.accepted_user_used, 0)
                        END,
                        'unlimited', i.accepted_user_quota = -1
                    )
                END
            ) ORDER BY i.created_at DESC, i.id DESC)
            FROM invitations_list i
        ), '[]'::jsonb),
        'tree_nodes', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'node_key', t.node_key,
                'parent_key', t.parent_key,
                'kind', t.kind,
                'label', t.label,
                'status', t.status,
                'invited_at', to_char(t.invited_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'quota', t.quota,
                'used', t.used,
                'remaining', t.remaining,
                'unlimited', t.unlimited
            ) ORDER BY t.path)
            FROM tree t
            WHERE NOT t.is_cycle
        ), '[]'::jsonb)
    );
$$;

COMMENT ON FUNCTION get_invitations_page_data(text)
    IS 'Returns the quota, the invitations created by one user and the flat nodes of that user private branch as one JSONB document.';

-- Returns the admin users page: the users matching the search, their current
-- quota and their active invitation count. The count uses the same status list
-- as create_invitation, so the moderator sees why a user cannot invite more.
-- Used by route: src/routes/(private)/admin/users/+page.server.js
CREATE OR REPLACE FUNCTION get_admin_users_page_data(
    _search text,
    _limit integer,
    _offset integer
) RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH active_counts AS (
        SELECT inviter_user_id, count(*)::int AS used
        FROM invitations
        WHERE invitation_status(
            accepted_at,
            revoked_at,
            rejected_at,
            approved_at,
            expires_at,
            moderation_expires_at
        ) IN ('awaiting_moderation', 'pending', 'accepted')
        GROUP BY inviter_user_id
    ),
    filtered AS (
        SELECT
            u.id,
            u.email,
            u.display_name,
            u.is_active,
            u.is_admin,
            u.invitation_quota,
            COALESCE(ac.used, 0) AS active_invitation_count
        FROM users u
        LEFT JOIN active_counts ac ON ac.inviter_user_id = u.id
        WHERE _search IS NULL
           OR _search = ''
           OR u.email ILIKE '%' || _search || '%'
           OR u.display_name ILIKE '%' || _search || '%'
    ),
    page AS (
        SELECT *
        FROM filtered
        ORDER BY email
        LIMIT _limit
        OFFSET _offset
    ),
    total AS (
        SELECT count(*)::int AS n FROM filtered
    )
    SELECT jsonb_build_object(
        'users', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', id,
                'email', email,
                'display_name', display_name,
                'is_active', is_active,
                'is_admin', is_admin,
                'invitation_quota', invitation_quota,
                'active_invitation_count', active_invitation_count
            ) ORDER BY email)
            FROM page
        ), '[]'::jsonb),
        'total', (SELECT n FROM total)
    );
$$;

COMMENT ON FUNCTION get_admin_users_page_data(TEXT, INT, INT)
    IS 'Returns the users matching _search (up to _limit rows from _offset) with their current quota and active invitation count, plus the total row count, as one JSONB document.';

-- Creates one invitation for a user. The row lock on users serializes two
-- creations by the same user, so the quota cannot be exceeded by a race.
-- The granted quota is capped by the inviter quota. With moderation enabled,
-- the invitation waits for the admin and its link validity starts at approval.
-- An administrator's invitation is approved at creation and never enters the
-- moderation queue: the admin does not moderate their own invitations.
-- Used by route: src/routes/(private)/invitations/+page.server.js
SET LOCAL client_min_messages = warning;

DROP FUNCTION IF EXISTS create_invitation(text, text, text, text, text, text, integer);

SET LOCAL client_min_messages = notice;

CREATE OR REPLACE FUNCTION create_invitation(
    _inviter_user_id text,
    _firstname text,
    _lastname text,
    _email text,
    _phone text,
    _locale text,
    _granted_invitation_quota integer,
    _email_requested boolean,
    _moderation_enabled boolean,
    _moderator_message text
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    _quota integer;
    _is_admin boolean;
    _needs_moderation boolean;
    _used integer;
    _invitation invitations%ROWTYPE;
BEGIN
    SELECT invitation_quota, is_admin
    INTO _quota, _is_admin
    FROM users
    WHERE id = _inviter_user_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'inviter_not_found');
    END IF;

    _needs_moderation := COALESCE(_moderation_enabled, false) AND NOT _is_admin;

    IF _firstname IS NULL
       OR _lastname IS NULL
       OR BTRIM(_firstname) = ''
       OR BTRIM(_lastname) = '' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'name_required');
    END IF;

    IF _granted_invitation_quota IS NULL OR _granted_invitation_quota < -1 THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'invalid_quota');
    END IF;

    IF _quota <> -1
       AND (_granted_invitation_quota = -1 OR _granted_invitation_quota > _quota) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'grant_exceeds_quota');
    END IF;

    IF _quota <> -1 THEN
        SELECT count(*)::int
        INTO _used
        FROM invitations
        WHERE inviter_user_id = _inviter_user_id
          AND invitation_status(
              accepted_at,
              revoked_at,
              rejected_at,
              approved_at,
              expires_at,
              moderation_expires_at
          ) IN ('awaiting_moderation', 'pending', 'accepted');

        IF _used >= _quota THEN
            RETURN jsonb_build_object('ok', false, 'reason', 'quota_exhausted');
        END IF;
    END IF;

    INSERT INTO invitations (
        inviter_user_id,
        firstname,
        lastname,
        email,
        phone,
        locale,
        granted_invitation_quota,
        email_requested,
        approved_at,
        moderation_expires_at,
        moderator_message
    )
    VALUES (
        _inviter_user_id,
        BTRIM(_firstname),
        BTRIM(_lastname),
        NULLIF(BTRIM(_email), ''),
        NULLIF(BTRIM(_phone), ''),
        _locale,
        _granted_invitation_quota,
        COALESCE(_email_requested, false),
        CASE WHEN _needs_moderation THEN NULL ELSE now() END,
        CASE WHEN _needs_moderation THEN now() + interval '15 days' ELSE NULL END,
        CASE WHEN _needs_moderation THEN NULLIF(BTRIM(_moderator_message), '') ELSE NULL END
    )
    RETURNING * INTO _invitation;

    RETURN jsonb_build_object(
        'ok', true,
        'invitation', jsonb_build_object(
            'id', _invitation.id,
            'token', _invitation.token,
            'expires_at', to_char(_invitation.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'moderation_expires_at', to_char(_invitation.moderation_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'approved', _invitation.approved_at IS NOT NULL
        )
    );
END;
$$;

COMMENT ON FUNCTION create_invitation(text, text, text, text, text, text, integer, boolean, boolean, text)
    IS 'Creates one invitation after checking the inviter quota and the granted quota cap; with moderation a non-admin invitation waits for approval, while an administrator invitation is approved at creation. Returns ok=false with a stable reason when refused.';

-- Used by route: src/routes/(public)/invitations/accept/[token]/+page.server.js
CREATE OR REPLACE FUNCTION get_invitation_accept_page_data(_token text)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    SELECT COALESCE((
        SELECT jsonb_build_object(
            'found', true,
            'status', invitation_status(
                i.accepted_at,
                i.revoked_at,
                i.rejected_at,
                i.approved_at,
                i.expires_at,
                i.moderation_expires_at
            ),
            'firstname', i.firstname,
            'lastname', i.lastname,
            'email', i.email,
            'inviter_display_name', u.display_name,
            'granted_invitation_quota', i.granted_invitation_quota,
            'moderation_note', i.moderation_note
        )
        FROM invitations i
        JOIN users u ON u.id = i.inviter_user_id
        WHERE i.token = _token
    ), jsonb_build_object('found', false));
$$;

COMMENT ON FUNCTION get_invitation_accept_page_data(text)
    IS 'Returns the public fields of one invitation by token, or found=false, as one JSONB document.';

-- Accepts one invitation: creates the account with the granted quota and the
-- language chosen on the page, marks the invitation accepted and returns the
-- new user. Only an approved invitation in the pending state can be accepted.
-- Used by route: src/routes/(public)/invitations/accept/[token]/+page.server.js
SET LOCAL client_min_messages = warning;

DROP FUNCTION IF EXISTS accept_invitation(text, text, text, text, text);

SET LOCAL client_min_messages = notice;

CREATE OR REPLACE FUNCTION accept_invitation(
    _token text,
    _user_id text,
    _email text,
    _display_name text,
    _password_hash text,
    _locale text
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    _invitation invitations%ROWTYPE;
    _status text;
    _account_email text;
    _account_display_name text;
BEGIN
    SELECT *
    INTO _invitation
    FROM invitations
    WHERE token = _token
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'invalid_token');
    END IF;

    _status := invitation_status(
        _invitation.accepted_at,
        _invitation.revoked_at,
        _invitation.rejected_at,
        _invitation.approved_at,
        _invitation.expires_at,
        _invitation.moderation_expires_at
    );

    IF _status <> 'pending' THEN
        RETURN jsonb_build_object('ok', false, 'reason', _status);
    END IF;

    _account_email := BTRIM(_email);
    _account_display_name := BTRIM(_display_name);

    IF _invitation.email IS NOT NULL
       AND lower(_account_email) <> lower(_invitation.email) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'email_mismatch');
    END IF;

    IF _invitation.email IS NOT NULL THEN
        _account_email := _invitation.email;
    END IF;

    IF _account_email IS NULL OR _account_email = '' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'email_required');
    END IF;

    IF _account_display_name IS NULL OR _account_display_name = '' THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'display_name_required');
    END IF;

    IF EXISTS (SELECT 1 FROM users WHERE lower(email) = lower(_account_email)) THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'email_taken');
    END IF;

    BEGIN
        INSERT INTO users (
            id,
            email,
            display_name,
            password_hash,
            locale,
            invitation_quota,
            consent_welcome_completed_at
        )
        VALUES (
            _user_id,
            _account_email,
            _account_display_name,
            _password_hash,
            _locale,
            _invitation.granted_invitation_quota,
            NULL
        );
    EXCEPTION WHEN unique_violation THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'email_taken');
    END;

    UPDATE invitations
    SET accepted_at = now(),
        accepted_user_id = _user_id
    WHERE id = _invitation.id;

    RETURN jsonb_build_object(
        'ok', true,
        'user', jsonb_build_object(
            'id', _user_id,
            'email', _account_email,
            'display_name', _account_display_name,
            'locale', _locale
        )
    );
END;
$$;

COMMENT ON FUNCTION accept_invitation(text, text, text, text, text, text)
    IS 'Creates the invited account with the chosen language and marks the invitation accepted; returns ok=false with a stable reason when refused.';

-- Admin moderation queue.
-- Used by route: src/routes/(private)/admin/invitations/+page.server.js
-- Used by route: src/routes/(api)/api/v1/admin/invitations/+server.js
CREATE OR REPLACE FUNCTION get_admin_invitations_page_data(_limit integer, _offset integer)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH awaiting AS (
        SELECT
            i.id,
            i.firstname,
            i.lastname,
            i.email,
            i.phone,
            i.locale,
            i.granted_invitation_quota,
            i.email_requested,
            i.moderator_message,
            i.created_at,
            i.moderation_expires_at,
            u.id AS inviter_user_id,
            u.display_name AS inviter_display_name,
            u.email AS inviter_email
        FROM invitations i
        JOIN users u ON u.id = i.inviter_user_id
        WHERE invitation_status(
            i.accepted_at,
            i.revoked_at,
            i.rejected_at,
            i.approved_at,
            i.expires_at,
            i.moderation_expires_at
        ) = 'awaiting_moderation'
        ORDER BY i.created_at, i.id
        LIMIT _limit
        OFFSET _offset
    ),
    total AS (
        SELECT count(*)::int AS n
        FROM invitations i
        WHERE invitation_status(
            i.accepted_at,
            i.revoked_at,
            i.rejected_at,
            i.approved_at,
            i.expires_at,
            i.moderation_expires_at
        ) = 'awaiting_moderation'
    ),
    processed AS (
        SELECT
            i.id,
            i.firstname,
            i.lastname,
            i.email,
            i.phone,
            i.locale,
            i.granted_invitation_quota,
            i.email_requested,
            i.moderator_message,
            i.created_at,
            i.approved_at,
            i.rejected_at,
            i.moderation_note,
            CASE WHEN i.rejected_at IS NOT NULL THEN 'rejected' ELSE 'approved' END AS decision,
            u.display_name AS inviter_display_name,
            moderator.display_name AS moderator_display_name
        FROM invitations i
        JOIN users u ON u.id = i.inviter_user_id
        LEFT JOIN users moderator ON moderator.id = i.moderated_by_user_id
        WHERE i.approved_at IS NOT NULL OR i.rejected_at IS NOT NULL
        ORDER BY COALESCE(i.rejected_at, i.approved_at) DESC, i.id DESC
        LIMIT _limit
    )
    SELECT jsonb_build_object(
        'invitations', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', a.id,
                'firstname', a.firstname,
                'lastname', a.lastname,
                'email', a.email,
                'phone', a.phone,
                'locale', a.locale,
                'granted_invitation_quota', a.granted_invitation_quota,
                'email_requested', a.email_requested,
                'moderator_message', a.moderator_message,
                'created_at', to_char(a.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'moderation_expires_at', to_char(a.moderation_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'inviter_user_id', a.inviter_user_id,
                'inviter_display_name', a.inviter_display_name,
                'inviter_email', a.inviter_email
            ) ORDER BY a.created_at, a.id)
            FROM awaiting a
        ), '[]'::jsonb),
        'history', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', p.id,
                'firstname', p.firstname,
                'lastname', p.lastname,
                'email', p.email,
                'phone', p.phone,
                'locale', p.locale,
                'granted_invitation_quota', p.granted_invitation_quota,
                'email_requested', p.email_requested,
                'moderator_message', p.moderator_message,
                'created_at', to_char(p.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'approved_at', to_char(p.approved_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'rejected_at', to_char(p.rejected_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'moderation_note', p.moderation_note,
                'decision', p.decision,
                'inviter_display_name', p.inviter_display_name,
                'moderator_display_name', p.moderator_display_name
            ) ORDER BY COALESCE(p.rejected_at, p.approved_at) DESC, p.id DESC)
            FROM processed p
        ), '[]'::jsonb),
        'total', (SELECT n FROM total)
    );
$$;

COMMENT ON FUNCTION get_admin_invitations_page_data(integer, integer)
    IS 'Returns the invitation moderation queue, the processed invitations with their moderator, and the queue total as one JSONB document.';

-- Approves one waiting invitation and starts the link validity. The returned
-- inviter fields let the caller send the approval notification. The external
-- email effects stay in the application, after this transaction.
-- Used by route: src/routes/(private)/admin/invitations/+page.server.js
-- Used by route: src/routes/(api)/api/v1/admin/invitations/[id]/approve/+server.js
SET LOCAL client_min_messages = warning;

DROP FUNCTION IF EXISTS approve_invitation(bigint);

SET LOCAL client_min_messages = notice;

CREATE OR REPLACE FUNCTION approve_invitation(_invitation_id bigint, _moderator_user_id text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    _invitation invitations%ROWTYPE;
    _inviter users%ROWTYPE;
    _status text;
BEGIN
    SELECT *
    INTO _invitation
    FROM invitations
    WHERE id = _invitation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'not_found');
    END IF;

    _status := invitation_status(
        _invitation.accepted_at,
        _invitation.revoked_at,
        _invitation.rejected_at,
        _invitation.approved_at,
        _invitation.expires_at,
        _invitation.moderation_expires_at
    );

    IF _status <> 'awaiting_moderation' THEN
        RETURN jsonb_build_object('ok', false, 'reason', _status);
    END IF;

    UPDATE invitations
    SET approved_at = now(),
        expires_at = now() + interval '15 days',
        moderation_expires_at = NULL,
        moderated_by_user_id = _moderator_user_id
    WHERE id = _invitation.id
    RETURNING * INTO _invitation;

    SELECT *
    INTO _inviter
    FROM users
    WHERE id = _invitation.inviter_user_id;

    RETURN jsonb_build_object(
        'ok', true,
        'invitation', jsonb_build_object(
            'id', _invitation.id,
            'token', _invitation.token,
            'firstname', _invitation.firstname,
            'lastname', _invitation.lastname,
            'email', _invitation.email,
            'locale', _invitation.locale,
            'email_requested', _invitation.email_requested,
            'expires_at', to_char(_invitation.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        ),
        'inviter', jsonb_build_object(
            'id', _inviter.id,
            'email', _inviter.email,
            'locale', _inviter.locale,
            'display_name', _inviter.display_name
        )
    );
END;
$$;

COMMENT ON FUNCTION approve_invitation(bigint, text)
    IS 'Approves one waiting invitation, records the moderator and starts its 15-day link validity; returns the invitation and inviter fields needed for the emails.';

-- Rejects one waiting invitation. The note is shown to the inviter and the
-- quota slot is freed.
-- Used by route: src/routes/(private)/admin/invitations/+page.server.js
-- Used by route: src/routes/(api)/api/v1/admin/invitations/[id]/reject/+server.js
SET LOCAL client_min_messages = warning;

DROP FUNCTION IF EXISTS reject_invitation(bigint, text);

SET LOCAL client_min_messages = notice;

CREATE OR REPLACE FUNCTION reject_invitation(_invitation_id bigint, _note text, _moderator_user_id text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    _invitation invitations%ROWTYPE;
    _status text;
BEGIN
    SELECT *
    INTO _invitation
    FROM invitations
    WHERE id = _invitation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('ok', false, 'reason', 'not_found');
    END IF;

    _status := invitation_status(
        _invitation.accepted_at,
        _invitation.revoked_at,
        _invitation.rejected_at,
        _invitation.approved_at,
        _invitation.expires_at,
        _invitation.moderation_expires_at
    );

    IF _status <> 'awaiting_moderation' THEN
        RETURN jsonb_build_object('ok', false, 'reason', _status);
    END IF;

    UPDATE invitations
    SET rejected_at = now(),
        moderation_note = NULLIF(BTRIM(_note), ''),
        moderation_expires_at = NULL,
        moderated_by_user_id = _moderator_user_id
    WHERE id = _invitation.id
    RETURNING * INTO _invitation;

    RETURN jsonb_build_object(
        'ok', true,
        'invitation', jsonb_build_object(
            'id', _invitation.id,
            'firstname', _invitation.firstname,
            'lastname', _invitation.lastname,
            'moderation_note', _invitation.moderation_note
        )
    );
END;
$$;

COMMENT ON FUNCTION reject_invitation(bigint, text, text)
    IS 'Rejects one waiting invitation, records the moderator, stores the optional reason and frees its quota slot.';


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

-- ─────────────────────────────────────────────────────────────────────────────

-- ─────────────────────────────────────────────────────────────────────────────
-- Consent collection
-- ─────────────────────────────────────────────────────────────────────────────

-- Reloaded on every migrate; the migration 00019_consent.sql creates the trigger.
CREATE OR REPLACE FUNCTION trigger_consent_config_versions_after_insert_notify()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    PERFORM pg_notify('consent_config_changed', NEW.fingerprint);
    RETURN NEW;
END;
$$;

-- The current configuration. The loader calls it at boot, after a notification
-- and when its safety TTL expires.
CREATE OR REPLACE FUNCTION get_consent_config()
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    SELECT COALESCE((
        SELECT jsonb_build_object(
            'revision', to_char(revision AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'fingerprint', fingerprint,
            'document', document,
            'appliedAt', to_char(applied_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
        )
        FROM consent_config_versions
        ORDER BY id DESC
        LIMIT 1
    ), 'null'::jsonb);
$$;

COMMENT ON FUNCTION get_consent_config()
    IS 'Returns the latest consent configuration as {revision, fingerprint, document, appliedAt}, or JSON null.';

-- The document already contains the per-consent availableAt merged by the sync.
-- A configuration is current when its fingerprint differs from the latest row.
-- The table lock serializes concurrent syncs (two replicas booting, a retry) so
-- the same content cannot be inserted twice. The trigger notifies listeners.
-- Used by route: src/routes/(api)/api/v1/admin/consents/+server.js
CREATE OR REPLACE FUNCTION sync_consent_config(
    _revision timestamp with time zone,
    _fingerprint text,
    _document jsonb
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    current_row consent_config_versions;
    inserted_row consent_config_versions;
    changed boolean := false;
BEGIN
    LOCK TABLE consent_config_versions IN SHARE ROW EXCLUSIVE MODE;

    SELECT * INTO current_row
    FROM consent_config_versions
    ORDER BY id DESC
    LIMIT 1;

    IF current_row.fingerprint IS DISTINCT FROM _fingerprint THEN
        INSERT INTO consent_config_versions (revision, fingerprint, document)
        VALUES (_revision, _fingerprint, _document)
        RETURNING * INTO inserted_row;

        changed := true;
        current_row := inserted_row;

        DELETE FROM consent_activity ca
        WHERE NOT EXISTS (
            SELECT 1
            FROM jsonb_array_elements(_document->'consents') AS c
            WHERE c->>'id' = ca.consent_id
              AND (c->>'version')::integer = ca.consent_version
        );
    END IF;

    RETURN jsonb_build_object(
        'changed', changed,
        'revision', to_char(current_row.revision AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'fingerprint', current_row.fingerprint,
        'appliedAt', to_char(current_row.applied_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END;
$$;

COMMENT ON FUNCTION sync_consent_config(timestamp with time zone, text, jsonb)
    IS 'Inserts one consent configuration atomically, notifies listeners and deletes connection counters for removed consent versions; returns {changed, revision, fingerprint, appliedAt}.';

-- Internal state of one user for every configured consent. The page functions,
-- the gate summary and the effective contract all read this one document.
CREATE OR REPLACE FUNCTION get_user_consent_details(_user_id text, _locale text)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH current_config AS (
        SELECT document
        FROM consent_config_versions
        ORDER BY id DESC
        LIMIT 1
    ),
    consents AS (
        SELECT consent, ordinality
        FROM current_config,
             jsonb_array_elements(current_config.document->'consents') WITH ORDINALITY AS c(consent, ordinality)
    ),
    answers AS (
        SELECT DISTINCT ON (statement_id)
            statement_id,
            statement_version,
            statement_fingerprint,
            config_revision,
            kind,
            accepted,
            option_id,
            answered_at
        FROM consent_answers
        WHERE user_id = _user_id
        ORDER BY statement_id, answered_at DESC, id DESC
    ),
    activity AS (
        SELECT consent_id, consent_version, connection_count
        FROM consent_activity
        WHERE user_id = _user_id
    ),
    states AS (
        SELECT
            c.consent,
            c.ordinality,
            c.consent->>'id' AS consent_id,
            (c.consent->>'version')::integer AS consent_version,
            c.consent->>'kind' AS kind,
            (c.consent->'required')::boolean AS required,
            COALESCE((c.consent->'refusalBlocks')::boolean, false) AS refusal_blocks,
            c.consent->'grace' AS grace,
            c.consent->>'default' AS default_value,
            c.consent->>'availableAt' AS available_at,
            a.statement_version AS answer_version,
            a.statement_fingerprint AS answer_fingerprint,
            a.config_revision AS answer_revision,
            a.accepted AS answer_accepted,
            a.option_id AS answer_option_id,
            a.answered_at AS answered_at,
            COALESCE(act.connection_count, 0) AS connection_count
        FROM consents c
        LEFT JOIN answers a ON a.statement_id = c.consent->>'id'
        LEFT JOIN activity act
            ON act.consent_id = c.consent->>'id'
           AND act.consent_version = (c.consent->>'version')::integer
    ),
    computed AS (
        SELECT
            s.*,
            (s.answer_version = s.consent_version) AS answered,
            CASE WHEN s.answer_version = s.consent_version THEN s.answer_accepted END AS current_accepted,
            CASE WHEN s.answer_version = s.consent_version THEN s.answer_option_id END AS current_option_id,
            CASE
                WHEN s.grace IS NULL THEN false
                WHEN s.grace->>'kind' = 'days' THEN
                    now() >= (s.available_at::timestamptz
                              + ((s.grace->>'days')::integer || ' days')::interval)
                WHEN s.grace->>'kind' = 'connections' THEN
                    s.connection_count > (s.grace->>'connections')::integer
                ELSE false
            END AS grace_reached
        FROM states s
    ),
    classified AS (
        SELECT
            c.*,
            CASE
                WHEN c.answered AND c.kind = 'boolean' AND c.refusal_blocks
                     AND c.current_accepted IS NOT TRUE THEN 'refused'
                WHEN c.answered THEN 'answered'
                WHEN c.required AND (c.grace IS NULL OR c.grace_reached) THEN 'mandatory'
                WHEN c.required THEN 'pending'
                ELSE 'optional'
            END AS state
        FROM computed c
    )
    SELECT COALESCE(jsonb_agg(
        jsonb_build_object(
            'id', consent_id,
            'version', consent_version,
            'kind', kind,
            'required', required,
            'refusalBlocks', refusal_blocks,
            'state', state,
            'value', CASE
                WHEN state IN ('answered', 'refused') THEN
                    CASE
                        WHEN kind = 'boolean' THEN
                            CASE WHEN current_accepted THEN 'accepted' ELSE 'refused' END
                        ELSE current_option_id
                    END
                WHEN state IN ('pending', 'optional') THEN default_value
                ELSE NULL
            END,
            'source', CASE
                WHEN state IN ('answered', 'refused') THEN 'answer'
                WHEN state IN ('pending', 'optional') THEN 'default'
                ELSE 'none'
            END,
            'default', default_value,
            'defaultLabel', CASE
                WHEN default_value IS NULL THEN NULL
                WHEN kind = 'boolean' THEN default_value
                ELSE COALESCE((
                    SELECT COALESCE(option->'label'->>_locale, option->'label'->>'en')
                    FROM jsonb_array_elements(COALESCE(consent->'options', '[]'::jsonb)) AS option
                    WHERE option->>'id' = default_value
                ), default_value)
            END,
            'grace', grace,
            'pendingUntil', CASE
                WHEN state = 'pending' AND grace->>'kind' = 'days' THEN
                    to_char(
                        (available_at::timestamptz
                         + ((grace->>'days')::integer || ' days')::interval) AT TIME ZONE 'UTC',
                        'YYYY-MM-DD"T"HH24:MI:SS"Z"'
                    )
                ELSE NULL
            END,
            'remainingConnections', CASE
                WHEN state = 'pending' AND grace->>'kind' = 'connections' THEN
                    GREATEST((grace->>'connections')::integer - connection_count, 0)
                ELSE NULL
            END,
            'answer', CASE WHEN answered THEN jsonb_build_object(
                'value', CASE
                    WHEN kind = 'boolean' THEN
                        CASE WHEN answer_accepted THEN 'accepted' ELSE 'refused' END
                    ELSE answer_option_id
                END,
                'version', answer_version,
                'contentFingerprint', answer_fingerprint,
                'configRevision', to_char(answer_revision AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'answeredAt', to_char(answered_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
            ) ELSE NULL END,
            'contentFingerprint', consent->>'contentFingerprint',
            'availableAt', CASE
                WHEN available_at IS NOT NULL THEN
                    to_char(available_at::timestamptz AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
                ELSE NULL
            END,
            'title', COALESCE(consent->'title'->>_locale, consent->'title'->>'en'),
            'description', COALESCE(consent->'description'->>_locale, consent->'description'->>'en'),
            'document', CASE
                WHEN consent->'document' IS NULL OR consent->'document' = 'null'::jsonb THEN NULL
                ELSE jsonb_build_object(
                    'url', consent->'document'->>'url',
                    'label', COALESCE(consent->'document'->'label'->>_locale, consent->'document'->'label'->>'en')
                )
            END,
            'options', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                    'id', option->>'id',
                    'label', COALESCE(option->'label'->>_locale, option->'label'->>'en')
                ) ORDER BY ordinality)
                FROM jsonb_array_elements(COALESCE(consent->'options', '[]'::jsonb)) WITH ORDINALITY AS o(option, ordinality)
            ), '[]'::jsonb)
        )
        ORDER BY ordinality
    ), '[]'::jsonb)
    FROM classified;
$$;

COMMENT ON FUNCTION get_user_consent_details(text, text)
    IS 'Internal document: every configured consent for one user with its state, effective value, default, grace details and resolved labels.';

-- The /consent page: the current configuration revision, the form token (the
-- consent versions only, per the chosen freshness rule) and the full details.
-- Used by route: src/routes/(consent)/consent/+page.server.js
CREATE OR REPLACE FUNCTION get_consent_page_data(_user_id text, _locale text)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH current_config AS (
        SELECT revision, fingerprint, document
        FROM consent_config_versions
        ORDER BY id DESC
        LIMIT 1
    )
    SELECT jsonb_build_object(
        'revision', to_char((SELECT revision FROM current_config) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'fingerprint', (SELECT fingerprint FROM current_config),
        'consentsFingerprint', (SELECT document->>'consentsFingerprint' FROM current_config),
        'consents', get_user_consent_details(_user_id, _locale)
    );
$$;

COMMENT ON FUNCTION get_consent_page_data(text, text)
    IS 'Returns the /consent page document: configuration revision, form token and every consent with its state.';

-- The /my/consents page: the same details plus the append-only answer history.
-- Used by route: src/routes/(private)/my/consents/+page.server.js
CREATE OR REPLACE FUNCTION get_user_consents_page_data(_user_id text, _locale text)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH current_config AS (
        SELECT revision, document
        FROM consent_config_versions
        ORDER BY id DESC
        LIMIT 1
    ),
    history AS (
        SELECT
            statement_id,
            statement_version,
            statement_fingerprint,
            config_revision,
            kind,
            accepted,
            option_id,
            answered_at
        FROM consent_answers
        WHERE user_id = _user_id
        ORDER BY answered_at DESC, id DESC
        LIMIT 200
    )
    SELECT jsonb_build_object(
        'revision', to_char((SELECT revision FROM current_config) AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'consentsFingerprint', (SELECT document->>'consentsFingerprint' FROM current_config),
        'consents', get_user_consent_details(_user_id, _locale),
        'history', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'statementId', statement_id,
                'statementVersion', statement_version,
                'statementFingerprint', statement_fingerprint,
                'configRevision', to_char(config_revision AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
                'kind', kind,
                'accepted', accepted,
                'optionId', option_id,
                'answeredAt', to_char(answered_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
            ) ORDER BY answered_at DESC)
            FROM history
        ), '[]'::jsonb)
    );
$$;

COMMENT ON FUNCTION get_user_consents_page_data(text, text)
    IS 'Returns the /my/consents page document: the configuration revision, the form token, the current state of every consent and the last 200 answers.';

-- The contract exposed to consuming projects. A downstream page function calls
-- it directly and gets one consent, not the whole configuration.
CREATE OR REPLACE FUNCTION get_user_effective_consent(_user_id text, _consent_id text, _locale text)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    SELECT COALESCE((
        SELECT value
        FROM jsonb_array_elements(get_user_consent_details(_user_id, _locale)) AS d(value)
        WHERE value->>'id' = _consent_id
    ), 'null'::jsonb);
$$;

COMMENT ON FUNCTION get_user_effective_consent(text, text, text)
    IS 'Returns one consent for one user: state, effective value, source, default, grace, answer and labels. The contract for consuming projects.';

-- The hook and the banner summary. The details are not returned: the page that
-- displays them calls its own page function.
CREATE OR REPLACE FUNCTION get_consent_gate_state(_user_id text, _locale text)
RETURNS jsonb
LANGUAGE sql
STABLE
PARALLEL SAFE
AS $$
    WITH details AS (
        SELECT value, ordinality
        FROM jsonb_array_elements(get_user_consent_details(_user_id, _locale))
             WITH ORDINALITY AS d(value, ordinality)
    ),
    pending AS (
        SELECT value, ordinality
        FROM details
        WHERE value->>'state' = 'pending'
    ),
    nearest AS (
        SELECT value
        FROM pending
        ORDER BY ordinality
        LIMIT 1
    )
    SELECT jsonb_build_object(
        'blocking', EXISTS (
            SELECT 1 FROM details
            WHERE value->>'state' IN ('mandatory', 'refused')
        ),
        'pendingCount', (SELECT count(*)::integer FROM pending),
        'nearest', COALESCE((
            SELECT jsonb_build_object(
                'kind', value->'grace'->>'kind',
                'until', value->>'pendingUntil',
                'remainingConnections', (value->>'remainingConnections')::integer,
                'defaultLabel', value->>'defaultLabel'
            )
            FROM nearest
        ), 'null'::jsonb)
    );
$$;

COMMENT ON FUNCTION get_consent_gate_state(text, text)
    IS 'Returns the hook and banner summary for one user: blocking, pendingCount and the first pending consent grace.';

-- Called by authHandle after a successful authentication when the activity
-- throttle allows it. The advisory lock serializes concurrent requests for the
-- same user; the 2h gap decides whether a new connection counters are incremented.
CREATE OR REPLACE FUNCTION record_user_activity(
    _user_id text,
    _connection_gap interval
) RETURNS jsonb
LANGUAGE plpgsql
AS $$
DECLARE
    previous timestamp with time zone;
    latest_document jsonb;
    is_connection boolean;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('consent_activity:' || _user_id)::bigint);

    SELECT last_seen_at INTO previous
    FROM user_activity
    WHERE user_id = _user_id
    FOR UPDATE;

    is_connection := previous IS NULL OR previous <= now() - _connection_gap;

    IF is_connection THEN
        SELECT document INTO latest_document
        FROM consent_config_versions
        ORDER BY id DESC
        LIMIT 1;

        IF latest_document IS NOT NULL THEN
            INSERT INTO consent_activity (
                user_id,
                consent_id,
                consent_version,
                connection_count,
                last_connection_at
            )
            SELECT
                _user_id,
                c->>'id',
                (c->>'version')::integer,
                1,
                now()
            FROM jsonb_array_elements(latest_document->'consents') AS c
            WHERE (c->>'required')::boolean
              AND c->'grace'->>'kind' = 'connections'
              AND NOT EXISTS (
                  SELECT 1
                  FROM consent_answers a
                  WHERE a.user_id = _user_id
                    AND a.statement_id = c->>'id'
                    AND a.statement_version = (c->>'version')::integer
              )
            ON CONFLICT (user_id, consent_id, consent_version)
            DO UPDATE SET
                connection_count = consent_activity.connection_count + 1,
                last_connection_at = now();
        END IF;
    END IF;

    INSERT INTO user_activity (user_id, last_seen_at)
    VALUES (_user_id, now())
    ON CONFLICT (user_id) DO UPDATE SET last_seen_at = now();

    RETURN jsonb_build_object(
        'connection', is_connection,
        'lastSeenAt', to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
    );
END;
$$;

COMMENT ON FUNCTION record_user_activity(text, interval)
    IS 'Records the last authenticated activity, increments the connection counters of pending connection-grace consents after the inactivity gap, and returns {connection, lastSeenAt}.';
