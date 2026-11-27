import { setTimeout as sleep } from "node:timers/promises";

import { error } from "@sveltejs/kit";
import { getRequestEvent, query } from "$app/server";

import { sql } from "#lib/server/pg.js";

const JOB_LIMIT = 20;
const REFRESH_MS = 1000;

// Live query for the jobs demo page. The first yielded document is rendered by
// SSR; later ones update the open page. The remote endpoint does not run the
// (private) layout guard, so the user check lives here.
export const getJobsDemo = query.live(async function* () {
    const event = getRequestEvent();

    if (!event.locals.user) {
        error(401, "Authentication required");
    }

    while (!event.request.signal.aborted) {
        const [row] = await sql.unsafe(
            `SELECT get_jobs_demo_page_data(
                _limit => $1::int
            ) AS data`,
            [JOB_LIMIT],
        );

        yield row.data;

        await sleep(REFRESH_MS, undefined, { signal: event.request.signal });
    }
});
