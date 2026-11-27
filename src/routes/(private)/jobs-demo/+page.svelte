<script>
    import { enhance } from "$app/forms";
    import { m } from "#lib/paraglide/messages.js";

    import { getJobsDemo } from "./_components/jobs.remote.js";

    const STATE_CLASSES = {
        pending: "text-gray-500",
        running: "text-blue-600",
        succeeded: "text-green-600",
        failed: "text-red-600",
    };

    let { form } = $props();

    const jobs = getJobsDemo();

    function progressPercent(job, now) {
        if (job.state !== "running" || !job.started_at) return 0;

        const durationMs = Number(job.seconds ?? 30) * 1000;
        const elapsedMs = now - new Date(job.started_at).getTime();

        return Math.min(100, Math.max(0, (elapsedMs / durationMs) * 100));
    }

    function heartbeatAge(job, now) {
        if (job.state !== "running" || !job.locked_at) return null;

        return Math.max(0, Math.round((now - new Date(job.locked_at).getTime()) / 1000));
    }
</script>

<svelte:head>
    <title>{m.jobs_demo_title()} — {m.app_name()}</title>
</svelte:head>

{#snippet jobsPage(data)}
    {@const now = new Date(data.now).getTime()}
    <main class="page px-5 pt-7 pb-16">
        <h1 class="text-xl font-bold mb-2">{m.jobs_demo_title()}</h1>
        <p class="text-sm text-gray-600 mb-5">{m.jobs_demo_intro()}</p>

        <form
            method="POST"
            action="?/enqueue"
            use:enhance
            class="flex items-end gap-2 mb-3"
        >
            <label class="flex flex-col">
                <span class="text-xs font-bold uppercase tracking-wider text-gray-500 mb-1">
                    {m.jobs_demo_label()}
                </span>
                <input
                    name="label"
                    maxlength="80"
                    placeholder={m.jobs_demo_label_placeholder()}
                    class="border border-gray-300 rounded px-2 py-1 text-sm w-64"
                />
            </label>
            <button
                type="submit"
                class="text-sm bg-blue-600 text-white rounded px-3 py-1.5 cursor-pointer"
            >
                {m.jobs_demo_start()}
            </button>
        </form>

        <p class="text-xs text-gray-500 mb-5">{m.jobs_demo_hint()}</p>

        {#if form?.message}
            <p class="text-sm text-red-600 mb-4">{form.message}</p>
        {/if}

        {#if data.jobs.length === 0}
            <p class="text-sm text-gray-500 italic">{m.jobs_demo_empty()}</p>
        {:else}
            <table class="w-full text-sm border-collapse">
                <thead>
                    <tr>
                        <th
                            class="text-left text-xs font-bold uppercase tracking-wider text-gray-500 pb-1.5 pr-2 border-b-2 border-gray-300"
                        >
                            {m.jobs_demo_column_id()}
                        </th>
                        <th
                            class="text-left text-xs font-bold uppercase tracking-wider text-gray-500 pb-1.5 pr-2 border-b-2 border-gray-300"
                        >
                            {m.jobs_demo_column_label()}
                        </th>
                        <th
                            class="text-left text-xs font-bold uppercase tracking-wider text-gray-500 pb-1.5 pr-2 border-b-2 border-gray-300"
                        >
                            {m.jobs_demo_column_state()}
                        </th>
                        <th
                            class="text-left text-xs font-bold uppercase tracking-wider text-gray-500 pb-1.5 pr-2 border-b-2 border-gray-300"
                        >
                            {m.jobs_demo_column_attempts()}
                        </th>
                        <th
                            class="text-left text-xs font-bold uppercase tracking-wider text-gray-500 pb-1.5 pr-2 border-b-2 border-gray-300"
                        >
                            {m.jobs_demo_column_heartbeat()}
                        </th>
                        <th
                            class="text-left text-xs font-bold uppercase tracking-wider text-gray-500 pb-1.5 pr-2 border-b-2 border-gray-300 w-40"
                        >
                            {m.jobs_demo_column_progress()}
                        </th>
                        <th
                            class="text-left text-xs font-bold uppercase tracking-wider text-gray-500 pb-1.5 pr-2 border-b-2 border-gray-300"
                        >
                            {m.jobs_demo_column_error()}
                        </th>
                        <th class="text-right text-xs pb-1.5 border-b-2 border-gray-300">
                            {m.jobs_demo_column_actions()}
                        </th>
                    </tr>
                </thead>
                <tbody>
                    {#each data.jobs as job (job.id)}
                        {@const progress = progressPercent(job, now)}
                        {@const heartbeat = heartbeatAge(job, now)}
                        <tr class="hover:bg-gray-50 align-top">
                            <td class="py-1.5 pr-2 border-b border-gray-200 font-mono text-xs text-gray-500">
                                {job.id}
                            </td>
                            <td class="py-1.5 pr-2 border-b border-gray-200">
                                {job.label ?? job.kind}
                            </td>
                            <td class="py-1.5 pr-2 border-b border-gray-200">
                                <span class="font-mono text-xs {STATE_CLASSES[job.state] ?? ''}">
                                    {job.state}
                                </span>
                            </td>
                            <td class="py-1.5 pr-2 border-b border-gray-200 text-gray-500">
                                {job.attempts} / {job.max_attempts}
                            </td>
                            <td class="py-1.5 pr-2 border-b border-gray-200 text-xs text-gray-500">
                                {heartbeat === null ? "—" : `${heartbeat} s`}
                            </td>
                            <td class="py-1.5 pr-2 border-b border-gray-200">
                                {#if job.state === "running"}
                                    <div class="flex items-center gap-2">
                                        <div class="w-24 h-2 bg-gray-200 rounded">
                                            <div
                                                class="h-2 rounded bg-blue-600"
                                                style="width: {progress}%"
                                            ></div>
                                        </div>
                                        <span class="text-xs text-gray-500">
                                            {Math.round(progress)}%
                                        </span>
                                    </div>
                                {:else}
                                    <span class="text-xs text-gray-400">—</span>
                                {/if}
                            </td>
                            <td
                                class="py-1.5 pr-2 border-b border-gray-200 text-xs text-gray-500 max-w-56 truncate"
                                title={job.last_error ?? ""}
                            >
                                {job.last_error ?? ""}
                            </td>
                            <td class="py-1.5 border-b border-gray-200 text-right whitespace-nowrap">
                                {#if job.state === "pending" || job.state === "running"}
                                    <form
                                        method="POST"
                                        action="?/stop"
                                        use:enhance
                                        class="inline"
                                    >
                                        <input
                                            type="hidden"
                                            name="id"
                                            value={job.id}
                                        />
                                        <button
                                            type="submit"
                                            class="text-xs text-red-600 hover:underline cursor-pointer"
                                        >
                                            {m.jobs_demo_stop()}
                                        </button>
                                    </form>
                                {/if}
                                {#if job.state === "running"}
                                    <span class="text-gray-300 mx-1">|</span>
                                    <form
                                        method="POST"
                                        action="?/crash"
                                        use:enhance
                                        class="inline"
                                    >
                                        <input
                                            type="hidden"
                                            name="id"
                                            value={job.id}
                                        />
                                        <button
                                            type="submit"
                                            class="text-xs text-red-600 hover:underline cursor-pointer"
                                        >
                                            {m.jobs_demo_kill()}
                                        </button>
                                    </form>
                                {/if}
                            </td>
                        </tr>
                    {/each}
                </tbody>
            </table>
        {/if}
    </main>
{/snippet}

{@render jobsPage(await jobs)}
