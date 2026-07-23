-- Foundation schema: tenancy, identity, sessions, invoices, settlement ledger,
-- durable client change feed, and client policy.

create table organizations (
    id          uuid primary key default gen_random_uuid(),
    name        text not null,
    nip         text,
    created_at  timestamptz not null default now()
);

create table users (
    id           uuid primary key default gen_random_uuid(),
    subject      text not null unique,   -- OIDC subject or local principal
    email        text,
    display_name text not null,
    created_at   timestamptz not null default now()
);

create table organization_members (
    organization_id uuid not null references organizations (id),
    user_id         uuid not null references users (id),
    role            text not null check (role in
                        ('owner', 'administrator', 'accountant', 'reviewer', 'viewer')),
    created_at      timestamptz not null default now(),
    primary key (organization_id, user_id)
);

-- Device sessions: one row per enrolled client installation.
create table device_sessions (
    id          uuid primary key default gen_random_uuid(),
    user_id     uuid not null references users (id),
    platform    text not null check (platform in ('ios', 'macos')),
    push_token  text,
    app_version text,
    os_version  text,
    created_at  timestamptz not null default now(),
    revoked_at  timestamptz
);

-- One-time enrollment tokens minted by `ksefolio-server bootstrap` or an admin.
create table enrollment_tokens (
    token_hash      bytea primary key,
    user_id         uuid not null references users (id),
    expires_at      timestamptz not null,
    used_at         timestamptz,
    created_at      timestamptz not null default now()
);

-- Rotating, device-bound refresh-token families. Tokens are stored only as
-- SHA-256 hashes. Reuse of a rotated token revokes the whole family.
create table refresh_tokens (
    id                uuid primary key default gen_random_uuid(),
    family_id         uuid not null,
    device_session_id uuid not null references device_sessions (id),
    user_id           uuid not null references users (id),
    token_hash        bytea not null unique,
    issued_at         timestamptz not null default now(),
    expires_at        timestamptz not null,
    rotated_at        timestamptz,
    revoked_at        timestamptz
);
create index refresh_tokens_family_idx on refresh_tokens (family_id);

-- Short-lived opaque access tokens (hash only).
create table access_tokens (
    token_hash        bytea primary key,
    user_id           uuid not null references users (id),
    device_session_id uuid not null references device_sessions (id),
    expires_at        timestamptz not null,
    created_at        timestamptz not null default now()
);
create index access_tokens_expiry_idx on access_tokens (expires_at);

create table invoices (
    id                 uuid primary key default gen_random_uuid(),
    organization_id    uuid not null references organizations (id),
    direction          text not null check (direction in ('receivable', 'payable')),
    counterparty_name  text not null,
    counterparty_nip   text,
    invoice_number     text not null,
    ksef_number        text,
    issue_date         date not null,
    due_date           date,
    currency           text not null check (currency ~ '^[A-Z]{3}$'),
    gross_amount       numeric(18, 2) not null,
    open_amount        numeric(18, 2) not null,
    payment_state      text not null check (payment_state in
                           ('unverified', 'unpaid', 'partiallyPaid', 'paid', 'overpaid')),
    resource_version   bigint not null default 1,
    created_at         timestamptz not null default now(),
    updated_at         timestamptz not null default now(),
    unique (organization_id, ksef_number)
);
create index invoices_org_due_idx on invoices (organization_id, due_date);
create index invoices_org_state_idx on invoices (organization_id, payment_state);

-- Append-only settlement ledger. Rows are never updated or deleted;
-- reversals are new events.
create table settlement_events (
    id              uuid primary key default gen_random_uuid(),
    organization_id uuid not null references organizations (id),
    invoice_id      uuid not null references invoices (id),
    kind            text not null check (kind in ('allocation', 'manual', 'reversal')),
    amount          numeric(18, 2) not null,
    currency        text not null check (currency ~ '^[A-Z]{3}$'),
    occurred_at     timestamptz not null,
    note            text,
    idempotency_key text,
    created_at      timestamptz not null default now(),
    unique (organization_id, idempotency_key)
);

-- Durable, ordered client change feed. Populated by triggers so no write path
-- can forget to record a change.
create table change_log (
    sequence         bigint generated always as identity primary key,
    organization_id  uuid not null references organizations (id),
    resource_type    text not null,
    resource_id      text not null,
    operation        text not null check (operation in ('upsert', 'delete')),
    resource_version text not null,
    payload          jsonb,
    created_at       timestamptz not null default now()
);
create index change_log_org_seq_idx on change_log (organization_id, sequence);

create table client_policies (
    organization_id              uuid primary key references organizations (id),
    ai_policy                    text not null default 'onDeviceOnly' check (ai_policy in
                                     ('aiDisabled', 'onDeviceOnly',
                                      'onDeviceWithDownloadableModels',
                                      'managedNetworkProviderAllowed')),
    spotlight_indexing_allowed   boolean not null default false,
    cache_retention_days         integer not null default 90,
    notification_preview_allowed boolean not null default false
);

-- Invoice summary as served to clients; single source for triggers and API.
create or replace function invoice_summary_json(inv invoices) returns jsonb
language sql immutable as $$
    select jsonb_build_object(
        'id', inv.id::text,
        'organizationID', inv.organization_id::text,
        'direction', inv.direction,
        'counterpartyName', inv.counterparty_name,
        'counterpartyNIP', inv.counterparty_nip,
        'invoiceNumber', inv.invoice_number,
        'ksefNumber', inv.ksef_number,
        'issueDate', inv.issue_date::text,
        'dueDate', inv.due_date::text,
        'grossAmount', jsonb_build_object(
            'amount', inv.gross_amount::text, 'currency', inv.currency),
        'openAmount', jsonb_build_object(
            'amount', inv.open_amount::text, 'currency', inv.currency),
        'paymentState', inv.payment_state,
        'resourceVersion', inv.resource_version::text
    )
$$;

-- BEFORE UPDATE: bump version. AFTER row events: record the change. The AFTER
-- trigger fires only for rows actually written, so ON CONFLICT DO UPDATE
-- produces exactly one change entry.
create or replace function bump_invoice_version() returns trigger
language plpgsql as $$
begin
    new.resource_version := old.resource_version + 1;
    new.updated_at := now();
    return new;
end;
$$;

create or replace function record_invoice_change() returns trigger
language plpgsql as $$
begin
    if tg_op = 'DELETE' then
        insert into change_log
            (organization_id, resource_type, resource_id, operation,
             resource_version, payload)
        values
            (old.organization_id, 'invoice', old.id::text, 'delete',
             old.resource_version::text, null);
        perform pg_notify('ksef_changes', old.organization_id::text);
        return old;
    end if;
    insert into change_log
        (organization_id, resource_type, resource_id, operation,
         resource_version, payload)
    values
        (new.organization_id, 'invoice', new.id::text, 'upsert',
         new.resource_version::text, invoice_summary_json(new));
    perform pg_notify('ksef_changes', new.organization_id::text);
    return new;
end;
$$;

create trigger invoices_version_bump
    before update on invoices
    for each row execute function bump_invoice_version();

create trigger invoices_change_log
    after insert or update or delete on invoices
    for each row execute function record_invoice_change();

-- Row-level security: tenant tables are readable only inside a transaction
-- that has SET LOCAL app.organization_id. FORCE applies it to the table owner
-- too, so the application role cannot accidentally bypass it.
do $$
declare tenant_table text;
begin
    foreach tenant_table in array
        array['invoices', 'settlement_events', 'change_log', 'client_policies']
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
