function trimmedEnv(name) {
    const value = process.env[name]?.trim();
    return value ? value : null;
}

export function load() {
    return {
        adminDisplayName: trimmedEnv("MY_APP_ADMIN_DISPLAY_NAME"),
        adminEmail: trimmedEnv("MY_APP_ADMIN_EMAIL"),
    };
}
