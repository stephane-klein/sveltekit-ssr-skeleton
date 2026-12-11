import { toJsonSchema } from "@valibot/to-json-schema";
import { apiTokenSyncSchema } from "#lib/server/api-schemas/api-token.js";
import { contactCreateSchema, contactUpdateSchema } from "#lib/server/api-schemas/contact.js";
import { userFieldsSchema, userPatchSchema, userSyncUpsertSchema } from "#lib/server/api-schemas/user.js";

// Request-body schemas are derived from the valibot schemas that actually
// validate the handlers, so the OpenAPI contract can never drift from the code.
// `$schema` is JSON-Schema-only metadata and must not appear in an OpenAPI 3.0
// component. `annotate` overlays examples/descriptions (which toJsonSchema does
// not emit) and the accurate `required` arrays on top of the derived structure.
const stripSchemaMeta = ({ $schema: _schema, ...rest }) => rest;

const annotate = (base, { required = base.required, props }) => ({
    ...base,
    required,
    properties: Object.fromEntries(
        Object.entries(base.properties).map(([name, schema]) => [
            name,
            props[name] ? { ...schema, ...props[name] } : schema,
        ]),
    ),
});

const upsertAnnotations = {
    email: { description: "User email address", example: "user@example.com" },
    display_name: { description: "Display name", example: "John Doe" },
    password: {
        description: "Optional. Users without a password sign in via magic link or reset their password",
        format: "password",
        example: "s3cur3!",
    },
    oidc_issuer: { description: "OIDC issuer URL", example: "https://auth.example.com" },
    oidc_subject: { description: "OIDC subject identifier", example: "johndoe" },
};

const roleAnnotations = {
    is_active: { description: "Whether the account is active. Omitted keeps the stored value on update." },
    is_admin: {
        description:
            "Whether the account can moderate invitations and change invitation quotas (/admin/invitations and /admin/users). Omitted keeps the stored value on update.",
    },
    invitation_quota: {
        type: "integer",
        minimum: -1,
        description:
            "Active invitations allowed: -1 unlimited, 0 forbidden, N invitations. Omitted keeps the stored value on update.",
        example: 5,
    },
};

// The upsert paths (PUT and sync) unconditionally require email + display_name;
// the POST body also uses this schema but omits `required` because the OIDC
// branch makes those fields conditionally optional.
const userUpsertJson = annotate(stripSchemaMeta(toJsonSchema(userFieldsSchema)), {
    required: ["email", "display_name"],
    props: upsertAnnotations,
});
// POST shares the same fields as the upsert but must not mark fields required,
// because the OIDC branch accepts a user with only an OIDC pair.
const userCreateJson = { ...userUpsertJson, required: [] };
const userPatchJson = annotate(stripSchemaMeta(toJsonSchema(userPatchSchema)), {
    required: [],
    props: {
        ...upsertAnnotations,
        ...roleAnnotations,
    },
});

// Contact request bodies are derived from the same schemas the handlers use, so
// `required` and `minLength` cannot drift from the validation.
const contactCreateJson = annotate(
    stripSchemaMeta(toJsonSchema(contactCreateSchema, { target: "openapi-3.0", errorMode: "ignore" })),
    {
        props: {
            firstname: { description: "Non-empty string; whitespace only is rejected.", example: "Alice" },
            lastname: { description: "Non-empty string; whitespace only is rejected.", example: "Martin" },
        },
    },
);
const contactUpdateJson = annotate(
    stripSchemaMeta(toJsonSchema(contactUpdateSchema, { target: "openapi-3.0", errorMode: "ignore" })),
    {
        props: {
            firstname: { description: "Optional. Non-empty string; null is rejected.", example: "Alice" },
            lastname: { description: "Optional. Non-empty string; null is rejected.", example: "Martin" },
        },
    },
);

// The sync payload accepts the same fields as the single-user upsert plus a
// `tokens` object. The token structure comes from apiTokenSyncSchema, so the
// contract stays aligned with the handler validation.
const tokenSyncJson = stripSchemaMeta(toJsonSchema(apiTokenSyncSchema, { target: "openapi-3.0", errorMode: "ignore" }));
const tokenUpsertJson = tokenSyncJson.properties.upsert.items;

const adminTokenUpsertJson = {
    ...tokenUpsertJson,
    properties: {
        name: {
            ...tokenUpsertJson.properties.name,
            description: "Stable token name, unique per user.",
            example: "demo",
        },
        token: {
            ...tokenUpsertJson.properties.token,
            description:
                "Raw token value (at least 32 characters). Omit it to let the server generate a value when the token is created.",
            example: "REPLACE_ME_ALICE_API_TOKEN_32_CHARS_MIN",
        },
        expires_at: {
            ...tokenUpsertJson.properties.expires_at,
            description:
                "Absolute expiration date. null means the token never expires; omit it to keep the current expiration.",
            example: "2027-06-01T00:00:00Z",
        },
    },
};

const adminTokenSyncJson = {
    ...tokenSyncJson,
    properties: {
        upsert: { ...tokenSyncJson.properties.upsert, items: adminTokenUpsertJson },
        delete: {
            ...tokenSyncJson.properties.delete,
            description: "Token names to delete for this user. Deleting an unknown name is a no-op.",
            example: ["old-token"],
        },
    },
};

const userSyncUpsertBase = annotate(
    stripSchemaMeta(toJsonSchema(userSyncUpsertSchema, { target: "openapi-3.0", errorMode: "ignore" })),
    {
        required: ["email", "display_name"],
        props: {
            ...upsertAnnotations,
            ...roleAnnotations,
            invited_by_email: {
                description:
                    "Optional. Email of the user who invited this account. Records an already-accepted invitation for the private invitation tree. Omitted keeps any recorded lineage; a different inviter than the recorded one is rejected with 409. The inviter must exist or be another upsert item.",
                example: "alice@example.com",
            },
        },
    },
);
const userSyncUpsertJson = {
    ...userSyncUpsertBase,
    properties: {
        ...userSyncUpsertBase.properties,
        tokens: { $ref: "#/components/schemas/AdminTokenSync" },
    },
};

export function GET() {
    return Response.json({
        openapi: "3.0.0",
        info: {
            title: "my-app API",
            version: "1.0.0",
            description: "REST API for my-app",
        },
        servers: [{ url: "" }],
        paths: {
            "/api/v1/admin/users": {
                get: {
                    summary: "List users (admin)",
                    security: [{ adminBearer: [] }],
                    parameters: [
                        { name: "cursor", in: "query", schema: { type: "string" }, description: "Pagination cursor" },
                        { name: "page_size", in: "query", schema: { type: "integer", default: 20, maximum: 100 } },
                    ],
                    responses: {
                        200: {
                            description: "List of users",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: {
                                                type: "array",
                                                items: { $ref: "#/components/schemas/AdminUser" },
                                            },
                                            next_cursor: { type: "string", nullable: true },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
                post: {
                    summary: "Create a user (admin)",
                    description:
                        "email and display_name are required; password is optional (users without one sign in via magic link or reset their password)",
                    security: [{ adminBearer: [] }],
                    requestBody: {
                        required: true,
                        content: {
                            "application/json": {
                                schema: userCreateJson,
                            },
                        },
                    },
                    responses: {
                        201: {
                            description: "User created",
                            headers: {
                                Location: {
                                    schema: { type: "string", format: "uri" },
                                    description: "URL of the created user",
                                },
                            },
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/AdminUser" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        409: { $ref: "#/components/responses/Conflict" },
                        422: { $ref: "#/components/responses/Unprocessable" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
                put: {
                    summary: "Upsert a user (admin, idempotent)",
                    description:
                        "Creates the user if no user with this email exists, otherwise fully replaces it. The email is the natural key.",
                    security: [{ adminBearer: [] }],
                    requestBody: {
                        required: true,
                        content: {
                            "application/json": {
                                schema: { $ref: "#/components/schemas/AdminUserUpsert" },
                            },
                        },
                    },
                    responses: {
                        200: {
                            description: "User created or updated",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/AdminUser" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        409: { $ref: "#/components/responses/Conflict" },
                        422: { $ref: "#/components/responses/Unprocessable" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/admin/users/{id}": {
                get: {
                    summary: "Get a user (admin)",
                    security: [{ adminBearer: [] }],
                    parameters: [{ name: "id", in: "path", required: true, schema: { type: "string" } }],
                    responses: {
                        200: {
                            description: "User details",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/AdminUser" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        404: { $ref: "#/components/responses/NotFound" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
                patch: {
                    summary: "Update a user (admin, partial)",
                    security: [{ adminBearer: [] }],
                    parameters: [{ name: "id", in: "path", required: true, schema: { type: "string" } }],
                    requestBody: {
                        required: true,
                        content: {
                            "application/json": {
                                schema: userPatchJson,
                            },
                        },
                    },
                    responses: {
                        200: {
                            description: "User updated",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/AdminUser" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        404: { $ref: "#/components/responses/NotFound" },
                        409: { $ref: "#/components/responses/Conflict" },
                        422: { $ref: "#/components/responses/Unprocessable" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
                delete: {
                    summary: "Delete a user (admin)",
                    security: [{ adminBearer: [] }],
                    parameters: [{ name: "id", in: "path", required: true, schema: { type: "string" } }],
                    responses: {
                        204: { description: "Deleted (no content)" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        404: { $ref: "#/components/responses/NotFound" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/admin/invitations": {
                get: {
                    summary: "List invitations waiting for moderation (admin)",
                    security: [{ adminBearer: [] }],
                    parameters: [
                        { name: "page_size", in: "query", schema: { type: "integer", default: 50, maximum: 100 } },
                        { name: "offset", in: "query", schema: { type: "integer", default: 0, minimum: 0 } },
                    ],
                    responses: {
                        200: {
                            description: "Invitation moderation queue",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: {
                                                type: "array",
                                                items: { $ref: "#/components/schemas/AdminInvitation" },
                                            },
                                            total: { type: "integer" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/admin/invitations/{id}/approve": {
                post: {
                    summary: "Approve one invitation (admin)",
                    security: [{ adminBearer: [] }],
                    parameters: [{ name: "id", in: "path", required: true, schema: { type: "string" } }],
                    responses: {
                        200: {
                            description:
                                "Invitation approved; the invitation email and creator notification are attempted",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: {
                                                type: "object",
                                                properties: {
                                                    invitee_email_sent: { type: "boolean" },
                                                    inviter_notified: { type: "boolean" },
                                                },
                                            },
                                        },
                                    },
                                },
                            },
                        },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        404: { $ref: "#/components/responses/NotFound" },
                        409: { $ref: "#/components/responses/Conflict" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/admin/invitations/{id}/reject": {
                post: {
                    summary: "Reject one invitation (admin)",
                    security: [{ adminBearer: [] }],
                    parameters: [{ name: "id", in: "path", required: true, schema: { type: "string" } }],
                    requestBody: {
                        required: false,
                        content: {
                            "application/json": {
                                schema: {
                                    type: "object",
                                    properties: {
                                        note: { type: "string", description: "Optional reason shown to the inviter" },
                                    },
                                },
                            },
                        },
                    },
                    responses: {
                        200: {
                            description: "Invitation rejected",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: {
                                                type: "object",
                                                properties: {
                                                    id: { type: "integer" },
                                                    firstname: { type: "string" },
                                                    lastname: { type: "string" },
                                                    moderation_note: { type: "string", nullable: true },
                                                },
                                            },
                                        },
                                    },
                                },
                            },
                        },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        404: { $ref: "#/components/responses/NotFound" },
                        409: { $ref: "#/components/responses/Conflict" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/admin/users/sync": {
                put: {
                    summary: "Bulk sync users and API tokens (admin, idempotent)",
                    description:
                        "Upserts the listed users (create or fully replace by email), applies the optional role fields, records declared invitation lineage, reconciles their API tokens and deletes the listed emails, all in a single atomic transaction. An omitted role field keeps the stored value. Deleting a non-existent email or token name is a no-op. Raw token values generated by the server are returned once in raw_tokens.",
                    security: [{ adminBearer: [] }],
                    requestBody: {
                        required: true,
                        content: {
                            "application/json": {
                                schema: {
                                    type: "object",
                                    properties: {
                                        upsert: {
                                            type: "array",
                                            items: { $ref: "#/components/schemas/AdminUserSyncUpsert" },
                                        },
                                        delete: {
                                            type: "array",
                                            items: {
                                                type: "object",
                                                required: ["email"],
                                                properties: {
                                                    email: {
                                                        type: "string",
                                                        format: "email",
                                                        example: "old@example.com",
                                                    },
                                                },
                                            },
                                        },
                                    },
                                },
                            },
                        },
                    },
                    responses: {
                        200: {
                            description: "Users synchronized",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/AdminUserSyncResult" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        409: { $ref: "#/components/responses/Conflict" },
                        422: { $ref: "#/components/responses/Unprocessable" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/admin/send-test-mail": {
                post: {
                    summary: "Send a test email with hardcoded subject and body (admin)",
                    description:
                        "Only the recipient address can be set — subject and text are hardcoded to prevent abuse.",
                    security: [{ adminBearer: [] }],
                    requestBody: {
                        required: false,
                        content: {
                            "application/json": {
                                schema: {
                                    type: "object",
                                    properties: {
                                        to: {
                                            type: "string",
                                            format: "email",
                                            example: process.env.TEST_EMAIL_TO || "user@example.com",
                                        },
                                    },
                                },
                            },
                        },
                    },
                    responses: {
                        200: {
                            description: "Email sent",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: {
                                                type: "object",
                                                properties: {
                                                    messageId: { type: "string", example: "<abc123@localhost>" },
                                                    to: { type: "string", format: "email" },
                                                    subject: { type: "string" },
                                                },
                                            },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/admin/consents": {
                put: {
                    summary: "Apply a consent configuration (admin)",
                    description:
                        "Validates the YAML file, merges the per-consent availability date, stores a new configuration version and notifies every application instance. The same content is idempotent.",
                    security: [{ adminBearer: [] }],
                    requestBody: {
                        required: true,
                        content: {
                            "application/yaml": {
                                schema: {
                                    type: "string",
                                    description: "The consent YAML file",
                                },
                            },
                        },
                    },
                    responses: {
                        200: {
                            description: "Configuration applied or unchanged",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: {
                                                type: "object",
                                                properties: {
                                                    changed: { type: "boolean" },
                                                    revision: { type: "string", format: "date-time" },
                                                    fingerprint: { type: "string" },
                                                    appliedAt: { type: "string", format: "date-time" },
                                                },
                                            },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        413: { $ref: "#/components/responses/PayloadTooLarge" },
                        500: { $ref: "#/components/responses/InternalError" },
                    },
                },
            },
            "/api/v1/contacts": {
                get: {
                    summary: "List contacts",
                    security: [{ bearerAuth: [] }],
                    responses: {
                        200: {
                            description: "List of contacts",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: {
                                                type: "array",
                                                items: { $ref: "#/components/schemas/Contact" },
                                            },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        403: { $ref: "#/components/responses/Forbidden" },
                    },
                },
                post: {
                    summary: "Create a contact",
                    security: [{ bearerAuth: [] }],
                    requestBody: {
                        required: true,
                        content: {
                            "application/json": {
                                schema: { $ref: "#/components/schemas/ContactCreate" },
                            },
                        },
                    },
                    responses: {
                        201: {
                            description: "Contact created",
                            headers: {
                                Location: {
                                    schema: { type: "string", format: "uri" },
                                    description: "URL of the created contact",
                                },
                            },
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/Contact" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        403: { $ref: "#/components/responses/Forbidden" },
                    },
                },
            },
            "/api/v1/contacts/{nanoid}": {
                get: {
                    summary: "Get a contact",
                    security: [{ bearerAuth: [] }],
                    parameters: [
                        {
                            name: "nanoid",
                            in: "path",
                            required: true,
                            schema: { type: "string", pattern: "^[0-9a-z]{10}$" },
                        },
                    ],
                    responses: {
                        200: {
                            description: "Contact details",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/Contact" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        403: { $ref: "#/components/responses/Forbidden" },
                        404: { $ref: "#/components/responses/NotFound" },
                    },
                },
                patch: {
                    summary: "Update a contact (partial)",
                    security: [{ bearerAuth: [] }],
                    parameters: [
                        {
                            name: "nanoid",
                            in: "path",
                            required: true,
                            schema: { type: "string", pattern: "^[0-9a-z]{10}$" },
                        },
                    ],
                    requestBody: {
                        required: true,
                        content: {
                            "application/json": {
                                schema: { $ref: "#/components/schemas/ContactUpdate" },
                            },
                        },
                    },
                    responses: {
                        200: {
                            description: "Contact updated",
                            content: {
                                "application/json": {
                                    schema: {
                                        type: "object",
                                        properties: {
                                            data: { $ref: "#/components/schemas/Contact" },
                                            _links: { $ref: "#/components/schemas/Links" },
                                        },
                                    },
                                },
                            },
                        },
                        400: { $ref: "#/components/responses/BadRequest" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        403: { $ref: "#/components/responses/Forbidden" },
                        404: { $ref: "#/components/responses/NotFound" },
                    },
                },
                delete: {
                    summary: "Delete a contact",
                    security: [{ bearerAuth: [] }],
                    parameters: [
                        {
                            name: "nanoid",
                            in: "path",
                            required: true,
                            schema: { type: "string", pattern: "^[0-9a-z]{10}$" },
                        },
                    ],
                    responses: {
                        204: { description: "Deleted (no content)" },
                        401: { $ref: "#/components/responses/Unauthorized" },
                        403: { $ref: "#/components/responses/Forbidden" },
                        404: { $ref: "#/components/responses/NotFound" },
                    },
                },
            },
        },
        components: {
            schemas: {
                Contact: {
                    type: "object",
                    properties: {
                        nanoid: { type: "string", pattern: "^[0-9a-z]{10}$", example: "a1b2c3d4e5" },
                        firstname: { type: "string", example: "Alice" },
                        lastname: { type: "string", example: "Martin" },
                        created_at: { type: "string", format: "date-time", example: "2026-07-11T09:00:00Z" },
                    },
                },
                ContactCreate: contactCreateJson,
                ContactUpdate: contactUpdateJson,
                Links: {
                    type: "object",
                    properties: {
                        self: {
                            type: "object",
                            properties: { href: { type: "string", format: "uri" } },
                        },
                        collection: {
                            type: "object",
                            properties: { href: { type: "string", format: "uri" } },
                        },
                    },
                },
                AdminUser: {
                    type: "object",
                    properties: {
                        id: { type: "string", example: "nano-id-abc123" },
                        email: { type: "string", format: "email", example: "user@example.com" },
                        display_name: { type: "string", example: "John Doe" },
                        oidc_issuer: { type: "string", nullable: true, example: "https://auth.example.com" },
                        oidc_subject: { type: "string", nullable: true, example: "johndoe" },
                        is_active: { type: "boolean", example: true },
                        is_admin: { type: "boolean", example: false },
                        invitation_quota: {
                            type: "integer",
                            minimum: -1,
                            example: 5,
                            description: "Active invitations allowed: -1 unlimited, 0 forbidden, N invitations",
                        },
                        created_at: { type: "string", format: "date-time", example: "2026-07-11T09:00:00+02:00" },
                        updated_at: { type: "string", format: "date-time", example: "2026-07-11T09:00:00+02:00" },
                    },
                },
                AdminInvitation: {
                    type: "object",
                    properties: {
                        id: { type: "integer", example: 42 },
                        firstname: { type: "string", example: "Jane" },
                        lastname: { type: "string", example: "Doe" },
                        email: { type: "string", format: "email", nullable: true },
                        phone: { type: "string", nullable: true },
                        locale: { type: "string", nullable: true, example: "fr" },
                        granted_invitation_quota: { type: "integer", example: 5 },
                        email_requested: { type: "boolean", example: true },
                        moderator_message: { type: "string", nullable: true },
                        created_at: { type: "string", format: "date-time" },
                        moderation_expires_at: { type: "string", format: "date-time" },
                        inviter_display_name: { type: "string", example: "Alice Admin" },
                        inviter_email: { type: "string", format: "email" },
                    },
                },
                AdminUserUpsert: {
                    ...userUpsertJson,
                },
                AdminUserSyncUpsert: {
                    ...userSyncUpsertJson,
                },
                AdminTokenSync: {
                    ...adminTokenSyncJson,
                },
                AdminRawToken: {
                    type: "object",
                    required: ["email", "name", "token"],
                    properties: {
                        email: { type: "string", format: "email", example: "alice@example.com" },
                        name: { type: "string", example: "demo" },
                        token: {
                            type: "string",
                            description:
                                "Raw token value. It is shown only in this response; store it now, it cannot be retrieved later.",
                            example: "VALUE_SHOWN_ONCE",
                        },
                    },
                },
                AdminTokenSyncResult: {
                    type: "object",
                    properties: {
                        created: { type: "integer", example: 1 },
                        updated: { type: "integer", example: 0 },
                        deleted: { type: "integer", example: 0 },
                        unchanged: { type: "integer", example: 2 },
                    },
                },
                UserPatch: {
                    ...userPatchJson,
                },
                AdminUserSyncResult: {
                    type: "object",
                    properties: {
                        created: { type: "integer", example: 1 },
                        updated: { type: "integer", example: 0 },
                        deleted: { type: "integer", example: 0 },
                        lineages: {
                            type: "object",
                            properties: {
                                created: { type: "integer", example: 1 },
                                unchanged: { type: "integer", example: 0 },
                            },
                        },
                        tokens: { $ref: "#/components/schemas/AdminTokenSyncResult" },
                        raw_tokens: {
                            type: "array",
                            items: { $ref: "#/components/schemas/AdminRawToken" },
                        },
                        users: {
                            type: "array",
                            items: { $ref: "#/components/schemas/AdminUser" },
                        },
                    },
                },
                ProblemDetail: {
                    type: "object",
                    properties: {
                        type: { type: "string", format: "uri", example: "about:blank" },
                        title: { type: "string" },
                        status: { type: "integer" },
                        detail: { type: "string" },
                        instance: { type: "string", format: "uri" },
                    },
                },
            },
            responses: {
                BadRequest: {
                    description: "Bad Request",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
                Unauthorized: {
                    description: "Unauthorized",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
                Forbidden: {
                    description: "Forbidden: the request is not allowed, or a mandatory consent is missing",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
                NotFound: {
                    description: "Not Found",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
                Conflict: {
                    description: "Conflict",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
                Unprocessable: {
                    description: "Unprocessable Entity",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
                PayloadTooLarge: {
                    description: "Payload Too Large",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
                InternalError: {
                    description: "Internal Server Error",
                    content: {
                        "application/problem+json": {
                            schema: { $ref: "#/components/schemas/ProblemDetail" },
                        },
                    },
                },
            },
            securitySchemes: {
                bearerAuth: {
                    type: "http",
                    scheme: "bearer",
                    description: "API token generated from /my/tokens or create-api-token CLI",
                },
                adminBearer: {
                    type: "http",
                    scheme: "bearer",
                    description: "Super admin token set via MY_APP_ADMIN_TOKEN environment variable",
                },
            },
        },
    });
}
