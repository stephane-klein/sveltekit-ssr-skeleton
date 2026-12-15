export const SCHEDULES = [
    // Example schedule. Replace it with the project's own cron tasks.
    {
        name: "demo.tick",
        kind: "demo.tick",
        cron: "* * * * *",
        timezone: "UTC",
        payload: {},
    },
    // Records yesterday's anonymous activity totals for /stats.
    {
        name: "stats.daily",
        kind: "stats.daily",
        cron: "15 0 * * *",
        timezone: "Europe/Paris",
        payload: {},
    },
];
