import * as yaml from "js-yaml";

const templates = import.meta.glob("./*.yaml", {
    query: "?raw",
    import: "default",
    eager: true,
});

const cache = new Map();

function load(name) {
    const raw = templates[`./${name}.yaml`];
    if (!raw) throw new Error(`Template not found: ${name}`);

    return cache.get(name) ?? cache.set(name, yaml.load(raw)).get(name);
}

function interpolate(template, vars) {
    return Object.entries(vars).reduce(
        (rendered, [key, value]) => rendered.replaceAll(`{{ ${key} }}`, () => String(value)),
        template,
    );
}

export function renderEmail(name, { locale, ...vars }) {
    const tpl = load(name);
    const t = tpl[locale] || tpl.en;

    return {
        subject: interpolate(t.subject, vars),
        text: interpolate(t.text, vars),
    };
}
