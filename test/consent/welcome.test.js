import assert from "node:assert/strict";
import test from "node:test";

import { shouldRedirectToConsentWelcome } from "../../src/lib/server/consent/welcome.js";

const pendingUser = { consentWelcomeCompletedAt: null };
const completedUser = { consentWelcomeCompletedAt: new Date("2026-12-11T00:00:00.000Z") };

test("redirects a new account from every page group", () => {
    for (const routeId of ["/(public)", "/(private)/dashboard", "/(consent)/consent"]) {
        assert.equal(shouldRedirectToConsentWelcome({ user: pendingUser, routeId, pathname: "/dashboard" }), true);
    }
});

test("exempts the welcome page and logout, with or without a trailing slash", () => {
    for (const pathname of ["/consent/welcome", "/consent/welcome/", "/logout", "/logout/"]) {
        assert.equal(
            shouldRedirectToConsentWelcome({
                user: pendingUser,
                routeId: pathname.startsWith("/consent") ? "/(consent)/consent/welcome" : "/(private)/logout",
                pathname,
            }),
            false,
        );
    }
});

test("does not redirect a completed account", () => {
    assert.equal(
        shouldRedirectToConsentWelcome({
            user: completedUser,
            routeId: "/(private)/dashboard",
            pathname: "/dashboard",
        }),
        false,
    );
});

test("ignores API, infra, endpoints and unauthenticated requests", () => {
    for (const routeId of ["/(api)/api/v1/contacts", "/(infra)/-/healthy", "/login/oidc/callback", null]) {
        assert.equal(
            shouldRedirectToConsentWelcome({ user: pendingUser, routeId, pathname: "/api/v1/contacts" }),
            false,
        );
    }

    assert.equal(
        shouldRedirectToConsentWelcome({ user: null, routeId: "/(private)/dashboard", pathname: "/dashboard" }),
        false,
    );
});

test("fails open when the completion date is missing", () => {
    assert.equal(
        shouldRedirectToConsentWelcome({ user: {}, routeId: "/(private)/dashboard", pathname: "/dashboard" }),
        false,
    );
});
