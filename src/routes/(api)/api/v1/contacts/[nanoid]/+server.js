import { safeParse } from "valibot";
import { contactUpdateSchema } from "#lib/server/api-schemas/contact.js";
import { sql } from "#lib/server/pg.js";
import { problem } from "#lib/server/problem.js";
import { requireUser } from "#lib/server/auth/require-user.js";

function contactLinks(nanoid) {
    return {
        self: { href: `/api/v1/contacts/${nanoid}` },
        collection: { href: "/api/v1/contacts" },
    };
}

export async function GET(event) {
    const authError = requireUser(event);
    if (authError) return authError;

    const [contact] =
        await sql`SELECT nanoid, firstname, lastname, created_at FROM contacts WHERE nanoid = ${event.params.nanoid}`;

    if (!contact) return problem(404, "Contact not found", event.request.url);

    return Response.json({
        data: contact,
        _links: contactLinks(contact.nanoid),
    });
}

export async function PATCH(event) {
    const authError = requireUser(event);
    if (authError) return authError;

    const [existing] = await sql`SELECT nanoid FROM contacts WHERE nanoid = ${event.params.nanoid}`;

    if (!existing) return problem(404, "Contact not found", event.request.url);

    const parsed = safeParse(contactUpdateSchema, await event.request.json());
    if (!parsed.success) {
        return problem(400, parsed.issues[0].message, event.request.url);
    }

    const { firstname, lastname } = parsed.output;

    const [contact] = await sql`
        UPDATE contacts
        SET firstname = COALESCE(${firstname?.trim() || null}, firstname),
            lastname  = COALESCE(${lastname?.trim() || null}, lastname)
        WHERE nanoid = ${event.params.nanoid}
        RETURNING nanoid, firstname, lastname, created_at
    `;

    return Response.json({
        data: contact,
        _links: contactLinks(contact.nanoid),
    });
}

export async function DELETE(event) {
    const authError = requireUser(event);
    if (authError) return authError;

    const [existing] = await sql`SELECT nanoid FROM contacts WHERE nanoid = ${event.params.nanoid}`;

    if (!existing) return problem(404, "Contact not found", event.request.url);

    await sql`DELETE FROM contacts WHERE nanoid = ${event.params.nanoid}`;

    return new Response(null, { status: 204 });
}
