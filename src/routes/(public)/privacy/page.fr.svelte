<script>
    let { adminDisplayName = null, adminEmail = null } = $props();
</script>

<main class="page-narrow px-5 pt-9 pb-24">
    <h1 class="mb-3 text-xl font-bold tracking-tight">Confidentialité</h1>
    <p class="mb-3 max-w-2xl text-sm text-gray-700">
        La fonctionnalité d’audit d’activité enregistre uniquement les données que vous avez autorisées dans la <a
            href="/my/consents"
            class="text-blue-600 no-underline hover:underline"
        >
            section consentements
        </a>.
    </p>
    <p class="max-w-2xl text-sm text-gray-700">
        En tant qu’administrateur du site, je {#if adminDisplayName || adminEmail}({adminDisplayName ||
                ""}{adminDisplayName && adminEmail ? ", " : ""}{#if adminEmail}<a
                    href={`mailto:${adminEmail}`}
                    class="text-blue-600 no-underline hover:underline"
                >
                    {adminEmail}
                </a>{/if})&#32;{/if}m’engage à ne jamais utiliser les journaux du serveur ou du reverse proxy pour
        reconstituer, mesurer ou agréger l’activité des comptes. Je m’engage aussi à ne pas exploiter d’autres données
        disponibles dans la base pour reconstituer une activité que votre consentement ne permet pas. Les journaux
        techniques me servent uniquement à la sécurité et au diagnostic des pannes.
    </p>
</main>
