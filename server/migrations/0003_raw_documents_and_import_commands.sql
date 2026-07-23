-- Raw documents, bank transaction counterparty fields, import idempotency commands.

create table raw_documents (
    id                uuid primary key default gen_random_uuid(),
    organization_id   uuid not null references organizations (id),
    sha256            text not null,
    object_key        text not null,
    content_type      text not null,
    byte_length       bigint not null,
    last_seen_at      timestamptz not null default now(),
    created_at        timestamptz not null default now(),
    unique (organization_id, sha256)
);

alter table bank_imports
    add column raw_document_id uuid references raw_documents (id),
    add column transaction_count integer not null default 0;

alter table bank_transactions
    add column counterparty_name text,
    add column counterparty_iban text,
    add column available_amount numeric(18, 2);

-- Available amount defaults to signed absolute amount at insert time in application code.
update bank_transactions set available_amount = amount where available_amount is null;
alter table bank_transactions alter column available_amount set not null;

create table bank_import_commands (
    organization_id  uuid not null references organizations (id),
    idempotency_key  text not null,
    import_id        uuid not null references bank_imports (id),
    result_status    integer not null,
    result_body      jsonb not null,
    created_at       timestamptz not null default now(),
    primary key (organization_id, idempotency_key)
);

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array[
        'raw_documents',
        'bank_import_commands'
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
