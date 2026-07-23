-- Invoice detail enrichment columns + bank-import reversal (append-only).

alter table invoices
    add column sale_date date,
    add column vat_amount numeric(18, 2),
    add column bank_accounts text[] not null default '{}'::text[];

-- Link allocations to bank transactions so import reversal can restore state
-- without deleting settlement history.
alter table settlement_events
    add column bank_transaction_id uuid references bank_transactions (id),
    add column reverses_event_id uuid references settlement_events (id);

-- Allow cancelling pending suggestions when an import is reversed.
alter table reconciliation_suggestions
    drop constraint if exists reconciliation_suggestions_status_check;
alter table reconciliation_suggestions
    add constraint reconciliation_suggestions_status_check
    check (status in ('pending', 'confirmed', 'rejected', 'cancelled'));

-- Durable reverse command log (idempotency + audit). Never delete rows.
create table bank_import_reversals (
    id               uuid primary key default gen_random_uuid(),
    organization_id  uuid not null references organizations (id),
    import_id        uuid not null references bank_imports (id),
    reason           text,
    created_at       timestamptz not null default now(),
    unique (organization_id, import_id)
);

create table bank_import_reversal_commands (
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
        'bank_import_reversals',
        'bank_import_reversal_commands'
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
