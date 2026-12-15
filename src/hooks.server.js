import { sequence } from "@sveltejs/kit/hooks";
import { redirect } from "@sveltejs/kit";
import { dev } from "$app/env";
import { getTextDirection, serverAsyncLocalStorage, toLocale } from "#lib/paraglide/runtime.js";
import { paraglideMiddleware } from "#lib/paraglide/server.js";
import {
    SESSION_COOKIE_NAME,
    SESSION_EXPIRES_IN_MS,
    authenticateApiToken,
    getSession,
    invalidateSession,
    recordApiTokenUse,
    renewSession,
    setSessionCookie,
} from "#lib/server/auth/index.js";
import { getConsentConfig, startConsentConfigListener } from "#lib/server/consent/config.js";
import { getConsentGateState, recordUserActivity } from "#lib/server/consent/store.js";
import { shouldRedirectToConsentWelcome } from "#lib/server/consent/welcome.js";
import { logger } from "#lib/server/logger.js";
import { renderDuration } from "#lib/server/metrics.js";
import { sql } from "#lib/server/pg.js";
import { runWithMetrics as runWithPgMetrics, summarize as summarizePgMetrics } from "#lib/server/pg-metrics.js";
import { installShutdown } from "#lib/server/lifecycle.js";
import { startJobWorker } from "#lib/server/jobs/worker.js";
import { logAutheliaConfig } from "#lib/server/auth/oidc.js";
import { problem } from "#lib/server/problem.js";
import { verifySmtpConnection } from "#lib/server/email/mailer.js";

export const init = async () => {
    installShutdown({ dev });
    logAutheliaConfig();
    verifySmtpConnection();

    // An invalid mounted file stops the process at boot, before the first
    // request. The listener then reloads every change written in the database.
    await getConsentConfig();
    await startConsentConfigListener();

    if (process.env.MY_APP_WORKER_MODE === "in-process") {
        startJobWorker()
            .then((worker) => {
                logger.info({ workerId: worker.workerId }, "Job worker started in the web process");
            })
            .catch((error) => {
                logger.error({ error }, "Failed to start the job worker");
            });
    }
};

const LOCALE_COOKIE = "locale";
const COOKIE_OPTS = { path: "/", maxAge: 34560000, sameSite: "lax", httpOnly: false };

async function authHandle({ event, resolve }) {
    // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
    event.locals.user = null;
    // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
    event.locals.lastSeenAt = null;

    // API token requests update the security activity, but they are not browser
    // presence and must not enter the consent-gated activity history.
    let browserSession = false;
    const sessionId = event.cookies.get(SESSION_COOKIE_NAME);

    if (sessionId) {
        const session = await getSession(sessionId);

        if (!session) {
            event.cookies.delete(SESSION_COOKIE_NAME, { path: "/" });
        } else {
            const nowMs = new Date().getTime();
            const expiresAtMs = session.expiresAt.getTime();

            if (!session.userIsActive || nowMs >= expiresAtMs) {
                await invalidateSession(session.id);
                event.cookies.delete(SESSION_COOKIE_NAME, { path: "/" });
            } else {
                if (nowMs >= expiresAtMs - SESSION_EXPIRES_IN_MS / 2) {
                    await renewSession(session.id);
                    setSessionCookie(event.cookies, session.id);
                }

                // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
                event.locals.user = session.user;
                // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
                event.locals.lastSeenAt = session.lastSeenAt;
                browserSession = true;
            }
        }
    }

    if (!event.locals.user) {
        const authHeader = event.request.headers.get("Authorization");

        if (authHeader?.startsWith("Bearer ")) {
            const raw = authHeader.slice(7);
            const token = await authenticateApiToken(raw);

            if (token?.expired) {
                // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
                event.locals.authFailure = "expired";
            } else if (token) {
                await recordApiTokenUse(token.id);

                // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
                event.locals.user = token.user;
                // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
                event.locals.lastSeenAt = token.lastSeenAt;
            }
        }
    }

    const user = event.locals.user;

    if (user) {
        const config = await getConsentConfig();
        const lastSeenAt = event.locals.lastSeenAt;
        const throttleMs = config.activityThrottleMinutes * 60 * 1000;
        const activityIsStale = !lastSeenAt || Date.now() - new Date(lastSeenAt).getTime() >= throttleMs;

        if (activityIsStale) {
            await recordUserActivity(user.id, config.connectionGapHours, browserSession);
        }
    }

    const rawCookieLocale = event.cookies.get(LOCALE_COOKIE);
    const effectiveLocale = toLocale(rawCookieLocale) ?? toLocale(event.locals.user?.locale);

    if (effectiveLocale) {
        // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
        event.locals.effectiveLocale = effectiveLocale;
        event.cookies.set(LOCALE_COOKIE, effectiveLocale, COOKIE_OPTS);
    } else if (rawCookieLocale) {
        event.cookies.delete(LOCALE_COOKIE, { path: "/" });
    }

    const route = event.route.id;

    if (route?.includes("(infra)")) {
        return resolve(event);
    }

    const end = renderDuration.startTimer({ route: route ?? "unknown" });
    const response = await resolve(event);

    end();

    return response;
}

// The invitation link opens in the language chosen by the inviter. The form
// then offers a preferred language field, preset to that value, for the account.
// The paraglide middleware runs after this handler, so it renders the current
// request in the invitation language.
async function acceptInvitationLocaleHandle({ event, resolve }) {
    if (!event.url.pathname.startsWith("/invitations/accept/")) {
        return resolve(event);
    }

    const token = event.params.token;
    if (!token) {
        return resolve(event);
    }

    const [invitation] = await sql`
        SELECT locale FROM invitations WHERE token = ${token}
    `;
    const locale = toLocale(invitation?.locale);

    if (locale) {
        // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
        event.locals.effectiveLocale = locale;
        event.cookies.set(LOCALE_COOKIE, locale, COOKIE_OPTS);
    }

    return resolve(event);
}

// Keeps an account created by signup or invitation acceptance on the one-time
// welcome screen until it is completed. The account's completion date is read
// from the session, so the gate adds no query. Page routes are covered; the API
// keeps the recurring consent gate below. Existing accounts are marked complete
// by the migration and never enter this gate.
async function consentWelcomeHandle({ event, resolve }) {
    if (
        shouldRedirectToConsentWelcome({
            user: event.locals.user,
            routeId: event.route.id,
            pathname: event.url.pathname,
        })
    ) {
        throw redirect(303, "/consent/welcome");
    }

    return resolve(event);
}

// Blocks the private area and the authenticated API until every blocking
// consent is satisfied. The check covers form actions too, because a layout
// load never runs for a POST. The consent pages themselves are exempt,
// otherwise the user could never answer. The gate summary is kept in locals so
// the private layout can render the pending banner without a second query.
const API_DOC_PATHS = new Set(["/api/reference", "/api/v1/openapi.json"]);

async function consentHandle({ event, resolve }) {
    const user = event.locals.user;

    if (!user) {
        return resolve(event);
    }

    const route = event.route.id;

    if (!route) {
        return resolve(event);
    }

    if (route.includes("(infra)") || route.includes("/(consent)")) {
        return resolve(event);
    }

    const isPrivate = route.startsWith("/(private)");
    const isApi = route.startsWith("/(api)");

    if (!isPrivate && !isApi) {
        return resolve(event);
    }

    if (route === "/(private)/logout") {
        return resolve(event);
    }

    if (isApi && API_DOC_PATHS.has(event.url.pathname)) {
        return resolve(event);
    }

    const config = await getConsentConfig();

    if (config.consents.length === 0) {
        return resolve(event);
    }

    const gate = await getConsentGateState(user.id, event.locals.effectiveLocale ?? "en");

    // eslint-disable-next-line no-param-reassign -- event.locals is SvelteKit's per-request store
    event.locals.consentGate = gate;

    if (!gate.blocking) {
        return resolve(event);
    }

    if (isApi) {
        return problem(403, "Consent required", event.request.url);
    }

    const returnTo = `${event.url.pathname}${event.url.search}`;

    throw redirect(303, `/consent?returnTo=${encodeURIComponent(returnTo)}`);
}

const paraglideHandle = ({ event, resolve }) =>
    paraglideMiddleware(event.request, ({ request, locale }) => {
        // eslint-disable-next-line no-param-reassign -- paraglide replaces the request to attach the locale
        event.request = request;

        const effectiveLocale = event.locals.effectiveLocale || locale;
        const outerStore = serverAsyncLocalStorage.getStore();

        return serverAsyncLocalStorage.run({ ...outerStore, locale: effectiveLocale }, () =>
            resolve(event, {
                transformPageChunk: ({ html }) =>
                    html
                        .replace("%paraglide.lang%", effectiveLocale)
                        .replace("%paraglide.dir%", getTextDirection(effectiveLocale)),
            }),
        );
    });

async function metricsHandle({ event, resolve }) {
    return runWithPgMetrics(async () => {
        const t0 = performance.now();

        const response = await resolve(event);

        const t1 = performance.now();
        const metrics = summarizePgMetrics();

        if (metrics) {
            // Server-Timing header is the transmission channel to TechInfoPopup
            // (not the idiomatic SvelteKit +page.server.js loader approach,
            // because these metrics belong to the request lifecycle itself,
            // not to any specific route)
            const phase = event.isDataRequest ? "csr" : "ssr";

            response.headers.set(
                "Server-Timing",
                [
                    `${phase}-pgcount;dur=${metrics.sqlQueryCount}`,
                    `${phase}-pgtime;dur=${metrics.totalQueryMs.toFixed(1)}`,
                    `${phase}-processing;dur=${(t1 - t0).toFixed(1)}`,
                ].join(", "),
            );
        }
        return response;
    });
}

/** @type {import('@sveltejs/kit/hooks').Handle} */
async function requestHandler({ event, resolve }) {
    const response = await resolve(event);

    // Prevent the one-time magic-login token (carried in the callback URL) from
    // leaking to third-party sites via the Referer header of subsequent requests.
    response.headers.set("Referrer-Policy", "no-referrer");

    return response;
}

export const handle = sequence(
    requestHandler,
    metricsHandle,
    authHandle,
    acceptInvitationLocaleHandle,
    consentWelcomeHandle,
    consentHandle,
    paraglideHandle,
);

export function handleError({ kind, error, event }) {
    const status = kind === "framework" ? error.status : undefined;

    if (!dev && status && status < 500) {
        return { message: status === 404 ? "Not Found" : "Client Error" };
    }

    if (dev && status === 404) {
        logger.warn({ url: event.url.toString() }, "Not found");
        return { message: "Not Found" };
    }

    logger.error({ error, url: event.url.toString() }, "Unhandled error");
    return { message: "Internal Error" };
}
