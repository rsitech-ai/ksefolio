-- Recoverable notification outbox claims.
--
-- Existing unpublished rows remain immediately claimable because claim fields
-- default to null and delivery_attempt defaults to zero.

alter table outbox_events
    add column claim_owner text,
    add column claim_expires_at timestamptz,
    add column delivery_attempt integer not null default 0,
    add constraint outbox_claim_pair check (
        (claim_owner is null and claim_expires_at is null)
        or (claim_owner is not null and claim_expires_at is not null)
    );

create index outbox_claim_idx
    on outbox_events (topic, claim_expires_at, created_at)
    where published_at is null;

alter table outbox_events enable row level security;
alter table outbox_events force row level security;

create policy tenant_isolation on outbox_events
    using (
        organization_id =
        current_setting('app.organization_id', true)::uuid
    )
    with check (
        organization_id =
        current_setting('app.organization_id', true)::uuid
    );

grant select, insert on table outbox_events to ksefolio_app;
grant select, update on table outbox_events to ksefolio_worker;
