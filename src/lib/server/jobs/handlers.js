import { setTimeout as sleep } from "node:timers/promises";

import { sql } from "#lib/server/pg.js";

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
};
