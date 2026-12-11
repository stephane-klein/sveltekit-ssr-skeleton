<script>
    import { page } from "$app/state";
    import { m } from "#lib/paraglide/messages.js";
    import { isCurrentPath, navLinkClass } from "#lib/shared/nav.js";
    import ConsentBanner from "./_components/ConsentBanner.svelte";

    let { data, children } = $props();

    const isCurrent = (href) => isCurrentPath(page.url.pathname, href);
</script>

<header class="border-b border-gray-300">
    <div
        class="page px-5 py-2 flex flex-col items-start gap-y-1 sm:flex-row sm:flex-wrap sm:items-baseline sm:justify-between sm:gap-x-6"
    >
        <a
            href="/dashboard"
            class="font-bold text-base no-underline whitespace-nowrap shrink-0"
        >
            {m.app_name()}
        </a>
        <nav
            aria-label={m.nav_main()}
            class="flex flex-wrap items-baseline gap-x-3 gap-y-1 text-sm"
        >
            <a
                href="/dashboard"
                aria-current={isCurrent("/dashboard") ? "page" : undefined}
                class={navLinkClass(isCurrent("/dashboard"))}
            >
                {m.nav_dashboard()}
            </a>
            <a
                href="/contacts"
                aria-current={isCurrent("/contacts") ? "page" : undefined}
                class={navLinkClass(isCurrent("/contacts"))}
            >
                {m.nav_contacts()}
            </a>
            {#if data.invitationsEnabled && data.canInvite}
                <a
                    href="/invitations"
                    aria-current={isCurrent("/invitations") ? "page" : undefined}
                    class={navLinkClass(isCurrent("/invitations"))}
                >
                    {m.nav_invitations()}
                </a>
            {/if}
            {#if data.isAdmin}
                <a
                    href="/admin/users"
                    aria-current={isCurrent("/admin") ? "true" : undefined}
                    class={navLinkClass(isCurrent("/admin"))}
                >
                    {m.nav_admin()}
                </a>
            {/if}
            <a
                href="/my/profile"
                aria-current={isCurrent("/my") ? "true" : undefined}
                class={navLinkClass(isCurrent("/my"))}
            >
                {m.nav_account()}
            </a>
            <a
                href="/logout"
                class={navLinkClass(false)}
            >
                {m.nav_sign_out()}
            </a>
        </nav>
    </div>
</header>

{#if data.consentBanner}
    <ConsentBanner
        gate={data.consentBanner}
        snoozeMinutes={data.bannerSnoozeMinutes}
    />
{/if}

{@render children()}
