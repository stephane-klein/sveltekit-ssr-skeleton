<script>
    import { m } from "#lib/paraglide/messages.js";
    import ConsentBanner from "./_components/ConsentBanner.svelte";

    let { data, children } = $props();
</script>

<header class="border-b border-gray-300">
    <div class="page px-5 py-2 flex items-center justify-between">
        <a
            href="/dashboard"
            class="font-bold text-base no-underline"
        >
            {m.app_name()}
        </a>
        <nav>
            <a
                href="/dashboard"
                class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
            >
                {m.nav_dashboard()}
            </a>
            |
            <a
                href="/contacts"
                class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
            >
                {m.nav_contacts()}
            </a>
            {#if data.invitationsEnabled && data.canInvite}
                |
                <a
                    href="/invitations"
                    class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
                >
                    {m.nav_invitations()}
                </a>
            {/if}
            {#if data.consentsEnabled}
                |
                <a
                    href="/my/consents"
                    class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
                >
                    {m.nav_consents()}
                </a>
            {/if}
            {#if data.isAdmin}
                |
                <a
                    href="/admin/users"
                    class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
                >
                    {m.nav_users()}
                </a>
                |
                <a
                    href="/admin/invitations"
                    class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
                >
                    {m.nav_moderation()}{#if data.pendingModerationCount > 0}
                        ({data.pendingModerationCount})
                    {/if}
                </a>
            {/if}
            |
            <a
                href="/jobs-demo"
                class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
            >
                {m.nav_jobs_demo()}
            </a>
            |
            <a
                href="/my/profile"
                class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
            >
                {m.nav_profile()}
            </a>
            |
            <a
                href="/my/preference"
                class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
            >
                {m.nav_preferences()}
            </a>
            |
            <a
                href="/my/tokens"
                class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
            >
                {m.nav_tokens()}
            </a>
            |
            <a
                href="/logout"
                class="text-sm text-gray-500 no-underline hover:text-blue-600 hover:underline"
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
