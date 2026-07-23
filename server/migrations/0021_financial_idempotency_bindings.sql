-- Bind every financial Idempotency-Key to one canonical command per tenant.
-- Raw request bodies and secrets are never stored; only a versioned SHA-256
-- fingerprint plus non-sensitive command/resource identity are retained.

create table financial_idempotency_commands (
    organization_id      uuid not null references organizations (id),
    idempotency_key      text not null,
    command_kind         text not null,
    resource_type        text not null,
    resource_identity    text not null,
    actor_user_id        uuid,
    fingerprint_version  text not null,
    request_fingerprint  text not null,
    created_at           timestamptz not null default now(),
    primary key (organization_id, idempotency_key),
    check (fingerprint_version = 'sha256-v1'),
    check (request_fingerprint ~ '^[0-9a-f]{64}$')
);

alter table financial_idempotency_commands enable row level security;
alter table financial_idempotency_commands force row level security;

create policy tenant_isolation on financial_idempotency_commands
    using (
        organization_id =
        current_setting('app.organization_id', true)::uuid
    )
    with check (
        organization_id =
        current_setting('app.organization_id', true)::uuid
    );

-- Manual settlements and settlement reversals historically reconstructed
-- replay responses from the invoice's current state. Persist the immutable
-- original command result instead; legacy null rows fail closed on replay.
alter table settlement_events
    add column idempotency_result_body jsonb;
