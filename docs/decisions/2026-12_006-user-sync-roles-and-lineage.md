---
status: accepted
date: 2026-12-11
decision-makers: Stéphane Klein
ai-assistants: DeepSeek V4.1 Flash (OpenCode Go)
---

# ADR 006 — Roles and invitation lineage in the admin user sync

## Context and Problem Statement

The admin endpoint `PUT /api/v1/admin/users/sync` reconciles users like a GitOps file: one payload creates, updates and deletes accounts, and re-applying it is safe.

Two facts about an account were missing from that payload:

- whether the account is an administrator, active, and how many invitations it may have;
- who invited whom.

The role fields existed on the `users` table and on `PATCH /api/v1/admin/users/{id}`. The sync did not accept them, and valibot removes unknown keys, so an `is_admin` key in the sync file was silently ignored.

The invitation lineage lived in `invitations.inviter_user_id` and `invitations.accepted_user_id`. Only the user-facing invitation flow wrote those columns. A provisioning file could not declare the link.

## Decision Drivers

- The sync stays declarative and idempotent.
- A payload that lists identities must not remove a right granted outside the file.
- An invitation is a historical fact. A configuration file must not rewrite it.
- The private invitation tree must stay finite and readable.
- No new role table and no second source of truth for the parent edge.

## Considered Options

- **A. Extend the sync payload, and record lineage as an already-accepted invitation row** — the role fields reuse `users`, and the invitation table stays the only source of the tree.
- **B. Add `users.invited_by_user_id`** — a second parent column next to the accepted invitation.
- **C. Keep the sync for identities only, and require `PATCH` plus a separate lineage call** — no contract change, but two or three round trips per account.

## Decision Outcome

Chosen option: **A. Extend the sync payload, and record lineage as an already-accepted invitation row**, because it keeps one source of truth and aligns with the existing invitation model.

### Optional role fields keep the stored value when omitted

The sync accepts `is_admin`, `is_active` and `invitation_quota`. When the field is absent on an existing account, the stored value is kept. When the field is absent on a new account, the column default applies. Declaring `false` or `0` is the explicit way to take a right back.

This is the only safe default for a file that declares identities. A full reset would silently strip an administrator role granted through the admin API.

### Lineage is an accepted invitation with no name pair

`invited_by_email` creates one `invitations` row with `accepted_at` and `accepted_user_id` set, and `inviter_user_id` resolved from the payload or the database.

The row has no first or last name, because the sync payload does not carry one. The migration `00023_invitation_provenance.sql` makes both columns nullable with a pair check. The invitation page shows the account display name, then the email. `approved_at` stays `NULL`, so the row never appears in the moderation history.

The row counts in the inviter's active invitations, as any accepted invitation does.

### Provenance is write-once

Re-applying the same `invited_by_email` is a no-op. A different inviter than the recorded one returns `409`. A self-invitation, an inviter deleted in the same batch, and a cycle return `422`.

The sync refuses a cycle before writing. The recursive tree query also carries `CYCLE node_key`, so a malformed row inserted by hand cannot make `/invitations` loop.

### Strengths and weaknesses of the chosen option

**Declarative and idempotent**

- Good, because one payload declares identities, roles and lineage.
- Good, because a second run reports no change.
- Bad, because provenance is not reconciled: correcting an inviter requires a deliberate database update.

**One source of truth**

- Good, because the tree keeps reading `invitations` only.
- Bad, because an imported row consumes the inviter's invitation quota.

**Truthful history**

- Good, because the sync does not invent a first and last name.
- Good, because `approved_at` stays `NULL` and the moderation history stays clean.
- Bad, because imported rows need a display fallback on the invitation page.

## Pros and Cons of the Other Options

### B. Add `users.invited_by_user_id`

**Strengths**

- The parent edge is one column on `users`.
- No nullable invitation names.

**Weaknesses**

- Two places store the parent edge: the column and the accepted invitation.
- The recursive tree query must merge two sources for the same branch.
- The existing invariant `idx_invitations_accepted_user_id` becomes ambiguous.

### C. Keep the sync for identities only

**Strengths**

- No contract change on the sync endpoint.

**Weaknesses**

- A GitOps runner needs the generated user ids before it can call `PATCH`.
- The lineage still has no admin entry point.
- The file is no longer the source of truth for roles.

## More Information

- `src/routes/(api)/api/v1/admin/users/sync/+server.js`
- `src/lib/server/user-sync.js`
- [`../../sqls/functions.sql`](../../sqls/functions.sql)
- [`../../sqls/migrations/00023_invitation_provenance.sql`](../../sqls/migrations/00023_invitation_provenance.sql)
