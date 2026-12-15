<script>
    import { page } from "$app/state";
    import { m } from "#lib/paraglide/messages.js";
    import { isCurrentPath, navLinkClass } from "#lib/shared/nav.js";

    let { data, children } = $props();

    const isCurrent = (href) => isCurrentPath(page.url.pathname, href);
</script>

<div class="border-b border-gray-200 bg-gray-50">
    <nav
        aria-label={m.nav_account()}
        class="page px-5 py-2 flex flex-wrap items-baseline gap-x-3 gap-y-1 text-sm"
    >
        <a
            href="/my/profile"
            aria-current={isCurrent("/my/profile") ? "page" : undefined}
            class={navLinkClass(isCurrent("/my/profile"))}
        >
            {m.nav_profile()}
        </a>
        <a
            href="/my/preference"
            aria-current={isCurrent("/my/preference") ? "page" : undefined}
            class={navLinkClass(isCurrent("/my/preference"))}
        >
            {m.nav_preferences()}
        </a>
        <a
            href="/my/tokens"
            aria-current={isCurrent("/my/tokens") ? "page" : undefined}
            class={navLinkClass(isCurrent("/my/tokens"))}
        >
            {m.nav_tokens()}
        </a>
        {#if data.consentsEnabled}
            <a
                href="/my/consents"
                aria-current={isCurrent("/my/consents") ? "page" : undefined}
                class={navLinkClass(isCurrent("/my/consents"))}
            >
                {m.nav_consents()}
            </a>
            <a
                href="/my/activity"
                aria-current={isCurrent("/my/activity") ? "page" : undefined}
                class={navLinkClass(isCurrent("/my/activity"))}
            >
                {m.nav_activity()}
            </a>
        {/if}
        <a
            href="/my/password"
            aria-current={isCurrent("/my/password") ? "page" : undefined}
            class={navLinkClass(isCurrent("/my/password"))}
        >
            {m.my_password_section()}
        </a>
    </nav>
</div>

{@render children()}
