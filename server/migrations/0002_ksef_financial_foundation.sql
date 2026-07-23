-- KSeF sync checkpoints, durable jobs/outbox, bank imports, invoice relations,
-- and enriched settlement/reconciliation review tables.

-- Per-role HWM checkpoints (Seller/Buyer/ThirdSubject/AuthorizedSubject).
create table ksef_sync_checkpoints (
    organization_id        uuid not null references organizations (id),
    ksef_context_id        uuid not null,
    subject_role           text not null check (subject_role in
                             ('seller', 'buyer', 'third_subject', 'authorized_subject')),
    permanent_storage_hwm  timestamptz,
    last_export_reference  text,
    updated_at             timestamptz not null default now(),
    primary key (organization_id, ksef_context_id, subject_role)
);

-- Durable job leases (FOR UPDATE SKIP LOCKED in application SQL).
create table jobs (
    id                uuid primary key default gen_random_uuid(),
    kind              text not null,
    payload           jsonb not null default '{}'::jsonb,
    state             text not null check (state in
                        ('pending', 'running', 'waiting_external', 'retry_scheduled',
                         'completed', 'dead_lettered', 'cancelled')),
    idempotency_key   text not null,
    attempt           integer not null default 0,
    lease_owner       text,
    lease_expires_at  timestamptz,
    created_at        timestamptz not null default now(),
    updated_at        timestamptz not null default now(),
    unique (kind, idempotency_key)
);
create index jobs_claim_idx on jobs (state, lease_expires_at);

create table outbox_events (
    id               uuid primary key default gen_random_uuid(),
    organization_id  uuid references organizations (id),
    topic            text not null,
    payload          jsonb not null,
    created_at       timestamptz not null default now(),
    published_at     timestamptz
);
create index outbox_unpublished_idx on outbox_events (published_at) where published_at is null;

-- Bank import quarantine → commit.
create table bank_imports (
    id                uuid primary key default gen_random_uuid(),
    organization_id   uuid not null references organizations (id),
    source_sha256     text not null,
    format_id         text not null,
    status            text not null check (status in
                        ('quarantined', 'parsed', 'committed', 'reversed', 'failed')),
    resource_version  bigint not null default 1,
    created_at        timestamptz not null default now(),
    unique (organization_id, source_sha256)
);

create table bank_transactions (
    id                uuid primary key default gen_random_uuid(),
    organization_id   uuid not null references organizations (id),
    import_id         uuid not null references bank_imports (id),
    fingerprint       text not null,
    fingerprint_version text not null default 'v1',
    booking_date      date not null,
    value_date        date,
    amount            numeric(18, 2) not null,
    currency          text not null check (currency ~ '^[A-Z]{3}$'),
    credit            boolean not null,
    source_reference  text,
    remittance        text,
    created_at        timestamptz not null default now(),
    unique (organization_id, fingerprint)
);

-- Immutable invoice document relations (corrections / advances).
create table invoice_relations (
    id               uuid primary key default gen_random_uuid(),
    organization_id  uuid not null references organizations (id),
    from_invoice_id  uuid not null references invoices (id),
    to_invoice_id    uuid not null references invoices (id),
    kind             text not null,
    created_at       timestamptz not null default now(),
    check (from_invoice_id <> to_invoice_id),
    unique (organization_id, from_invoice_id, to_invoice_id, kind)
);

-- Reconciliation suggestions + review idempotency.
create table reconciliation_suggestions (
    id                   uuid primary key default gen_random_uuid(),
    organization_id      uuid not null references organizations (id),
    bank_transaction_id  uuid not null references bank_transactions (id),
    invoice_id           uuid not null references invoices (id),
    engine_version       text not null,
    confidence           integer not null,
    features             jsonb not null,
    status               text not null check (status in
                           ('pending', 'confirmed', 'rejected')),
    resource_version     bigint not null default 1,
    created_at           timestamptz not null default now()
);

create table reconciliation_commands (
    organization_id           uuid not null references organizations (id),
    idempotency_key           text not null,
    suggestion_id             uuid not null references reconciliation_suggestions (id),
    action                    text not null check (action in ('confirm', 'reject')),
    expected_resource_version bigint not null,
    result_status             integer not null,
    result_body               jsonb,
    created_at                timestamptz not null default now(),
    primary key (organization_id, idempotency_key)
);

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array[
        'ksef_sync_checkpoints',
        'bank_imports',
        'bank_transactions',
        'invoice_relations',
        'reconciliation_suggestions',
        'reconciliation_commands'
    ]
    loop
        execute format('alter table %I enable row level security', tenant_table);
        execute format('alter table %I force row level security', tenant_table);
        execute format(
            'create policy tenant_isolation on %I using '
            || '(organization_id = current_setting(''app.organization_id'', true)::uuid) '
            || 'with check '
            || '(organization_id = current_setting(''app.organization_id'', true)::uuid)',
            tenant_table);
    end loop;
end;
$$;
