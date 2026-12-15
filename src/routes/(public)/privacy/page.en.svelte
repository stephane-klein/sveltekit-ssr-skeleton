<script>
    let { adminDisplayName = null, adminEmail = null } = $props();
</script>

<main class="page-narrow px-5 pt-9 pb-24">
    <h1 class="mb-3 text-xl font-bold tracking-tight">Privacy</h1>
    <p class="mb-3 max-w-2xl text-sm text-gray-700">
        The activity audit feature records only the data you allowed in the <a
            href="/my/consents"
            class="text-blue-600 no-underline hover:underline"
        >
            consents section
        </a>.
    </p>
    <p class="max-w-2xl text-sm text-gray-700">
        As the site administrator, I {#if adminDisplayName || adminEmail}({adminDisplayName || ""}{adminDisplayName &&
            adminEmail
                ? ", "
                : ""}{#if adminEmail}<a
                    href={`mailto:${adminEmail}`}
                    class="text-blue-600 no-underline hover:underline"
                >
                    {adminEmail}
                </a>{/if})&#32;{/if}commit to never using the server or reverse proxy logs to reconstruct, measure or
        aggregate account activity. I also commit to not using other data available in the database to reconstruct
        activity that your consent does not allow. I use technical logs only for security and for diagnosing outages.
    </p>
</main>
