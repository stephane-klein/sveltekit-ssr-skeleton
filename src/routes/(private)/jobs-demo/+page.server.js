import { fail, redirect } from "@sveltejs/kit";

import { enqueueJob } from "#lib/server/jobs/enqueue.js";
import { sql } from "#lib/server/pg.js";

const JOB_SECONDS = 30;
const LABEL_MAX_LENGTH = 80;

function requireUser(event) {
    if (!event.locals.user) {
        throw redirect(303, "/login");
    }
}

function readJobId(form) {
    const id = Number(form.get("id"));
    return Number.isSafeInteger(id) && id > 0 ? id : null;
}

export const actions = {
    enqueue: async (event) => {
        requireUser(event);

        const form = await event.request.formData();
        const label = String(form.get("label") ?? "")
            .trim()
            .slice(0, LABEL_MAX_LENGTH);

        await enqueueJob("demo.process", {
            label: label || "untitled",
            seconds: JOB_SECONDS,
        });

        return { enqueued: true };
    },

    stop: async (event) => {
        requireUser(event);

        const id = readJobId(await event.request.formData());
        if (id === null) return fail(400, { message: "Invalid job id" });

        const [row] = await sql.unsafe(
            `SELECT stop_job(
                _id => $1::bigint
            ) AS state`,
            [id],
        );

        return { stopped: row?.state ?? null };
    },

    crash: async (event) => {
        requireUser(event);

        const id = readJobId(await event.request.formData());
        if (id === null) return fail(400, { message: "Invalid job id" });

        const [row] = await sql.unsafe(
            `SELECT simulate_worker_crash(
                _id => $1::bigint
            ) AS state`,
            [id],
        );

        return { crashed: row?.state ?? null };
    },
};
