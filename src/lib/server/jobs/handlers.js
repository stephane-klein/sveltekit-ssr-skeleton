import { setTimeout as sleep } from "node:timers/promises";

import { sendMail } from "#lib/server/email/mailer.js";
import { sql } from "#lib/server/pg.js";

function readEmailMessage(payload) {
    const { to, subject, text, html } = payload ?? {};

    if (typeof to !== "string" || to.trim() === "") {
        throw new Error("payload.to must be a non-empty string");
    }

    if (typeof subject !== "string" || subject.trim() === "") {
        throw new Error("payload.subject must be a non-empty string");
    }

    if (typeof text !== "string" || text === "") {
        throw new Error("payload.text must be a non-empty string");
    }

    if (html !== undefined && typeof html !== "string") {
        throw new Error("payload.html must be a string when present");
    }

    return { to, subject, text, ...(html === undefined ? {} : { html }) };
}

function readInvitationId(payload) {
    const invitationId = payload?.invitationId;

    if (typeof invitationId !== "string" || !/^\d+$/.test(invitationId)) {
        throw new Error("payload.invitationId must be a numeric string");
    }

    return invitationId;
}

async function emailSend(_payload, { transientPayload }) {
    const info = await sendMail(readEmailMessage(transientPayload));
    return { messageId: info.messageId };
}

async function emailInvitation(payload, { transientPayload }) {
    const message = readEmailMessage(transientPayload);
    const invitationId = readInvitationId(payload);
    const info = await sendMail(message);

    await sql`
        INSERT INTO invitation_email_sends (invitation_id, recipient)
        VALUES (${invitationId}::bigint, ${message.to})
    `;

    return { messageId: info.messageId };
}

async function emailInviterNotification(payload, { transientPayload }) {
    const message = readEmailMessage(transientPayload);
    const invitationId = readInvitationId(payload);
    const info = await sendMail(message);

    await sql`
        UPDATE invitations
        SET inviter_notified_at = now()
        WHERE id = ${invitationId}::bigint
    `;

    return { messageId: info.messageId };
}

// The demo handlers are examples. Replace them with the project's own handlers.
async function demoWait(payload, { signal, workerId }) {
    const seconds = Number(payload?.seconds ?? 0);

    if (!Number.isFinite(seconds) || seconds < 0 || seconds > 60) {
        throw new Error("payload.seconds must be a number between 0 and 60");
    }

    await sleep(seconds * 1000, undefined, { signal });

    return { waitedSeconds: seconds, workerId };
}

function demoTick(_payload, { workerId }) {
    return { ranAt: new Date().toISOString(), workerId };
}

// Sleeps for payload.seconds and returns, unless the job is stopped or the
// worker loses the claim. It reads its own row to notice both cases.
async function demoProcess(payload, { job, signal, workerId }) {
    const label = String(payload?.label ?? "").slice(0, 80);
    const seconds = Math.min(Math.max(Number(payload?.seconds ?? 30), 1), 60);

    for (let elapsed = 1; elapsed <= seconds; elapsed += 1) {
        await sleep(1000, undefined, { signal });

        const [row] = await sql`
            SELECT state, attempts
            FROM jobs
            WHERE id = ${job.id}
        `;

        if (row?.state !== "running" || row.attempts !== job.attempts) {
            return { label, stopped: true, ranSeconds: elapsed, workerId };
        }
    }

    return {
        label,
        finishedAt: new Date().toISOString(),
        ranSeconds: seconds,
        workerId,
    };
}

// Writes the anonymous active account totals for yesterday (Europe/Paris).
// The upsert on the day column makes the handler safe to replay.
async function statsDaily() {
    const [row] = await sql.unsafe(
        `SELECT upsert_site_daily_stats(
            _day => ((now() AT TIME ZONE 'Europe/Paris')::date - 1)
        ) AS doc`,
    );

    return row.doc;
}

export const JOB_HANDLERS = {
    // Example entries. Replace them with the project's own handlers.
    "demo.wait": demoWait,
    "demo.tick": demoTick,
    "demo.process": demoProcess,
    // Real handlers.
    "stats.daily": statsDaily,
    "email.send": emailSend,
    "email.invitation": emailInvitation,
    "email.inviter_notification": emailInviterNotification,
};
