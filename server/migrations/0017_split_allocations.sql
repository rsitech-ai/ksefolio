-- Design §18.2: one-to-many + many-to-one bank↔invoice allocations.
-- Expose availableAmount on bank wire; durable idempotent command log.

create or replace function bank_transaction_json(tx bank_transactions) returns jsonb
language sql immutable as $$
    select jsonb_build_object(
        'id', tx.id::text,
        'organizationID', tx.organization_id::text,
        'bookingDate', tx.booking_date::text,
        'amount', jsonb_build_object(
            'amount', tx.amount::text, 'currency', tx.currency),
        'availableAmount', jsonb_build_object(
            'amount', tx.available_amount::text, 'currency', tx.currency),
        'credit', tx.credit,
        'remittance', tx.remittance,
        'counterpartyName', tx.counterparty_name,
        'resourceVersion', tx.resource_version::text
    )
$$;

-- Durable idempotent command log for multi-line allocation batches.
-- kind=split: one bank → many invoices (bank_transaction_id set).
-- kind=combine: many banks → one invoice (invoice_id set).
create table settlement_allocation_commands (
    organization_id  uuid not null references organizations (id),
    idempotency_key  text not null,
    kind             text not null check (kind in ('split', 'combine')),
    bank_transaction_id uuid references bank_transactions (id),
    invoice_id       uuid references invoices (id),
    result_status    integer not null,
    result_body      jsonb not null,
    created_at       timestamptz not null default now(),
    primary key (organization_id, idempotency_key),
    check (
        (kind = 'split' and bank_transaction_id is not null)
        or (kind = 'combine' and invoice_id is not null)
    )
);

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array['settlement_allocation_commands']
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
