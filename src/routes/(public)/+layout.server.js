import { isSignupEnabled } from "#lib/server/auth/signup.js";

export function load() {
    return {
        signupEnabled: isSignupEnabled(),
    };
}
