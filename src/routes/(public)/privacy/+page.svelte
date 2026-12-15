<script>
    import { getLocale } from "#lib/paraglide/runtime.js";
    import { m } from "#lib/paraglide/messages.js";
    import PageEn from "./page.en.svelte";
    import PageFr from "./page.fr.svelte";

    let { data } = $props();

    const locale = $derived(getLocale());
</script>

<svelte:head>
    <title>{m.privacy_title()} — {m.app_name()}</title>
</svelte:head>

<header class="border-b border-gray-300">
    <div class="page px-5 py-2">
        <a
            href="/"
            class="font-bold text-base no-underline hover:underline"
        >
            {m.app_name()}
        </a>
    </div>
</header>

{#if locale === "fr"}
    <PageFr
        adminDisplayName={data.adminDisplayName}
        adminEmail={data.adminEmail}
    />
{:else}
    <PageEn
        adminDisplayName={data.adminDisplayName}
        adminEmail={data.adminEmail}
    />
{/if}
