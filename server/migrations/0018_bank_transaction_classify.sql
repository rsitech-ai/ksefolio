-- Design §8.6: classify bank transactions as duplicate/irrelevant/other
alter table bank_transactions
    add column classification text
        check (classification is null
            or classification in ('duplicate', 'irrelevant', 'other')),
    add column classification_note text;
create or replace function bank_transaction_json(tx bank_transactions) returns jsonb
language sql immutable as $$
    select jsonb_strip_nulls(jsonb_build_object(
        'id', tx.id::text,
        'organizationID', tx.organization_id::text,
        'bookingDate', tx.booking_date::text,
        'amount', jsonb_build_object('amount', tx.amount::text, 'currency', tx.currency),
        'availableAmount', jsonb_build_object('amount', tx.available_amount::text, 'currency', tx.currency),
        'credit', tx.credit,
        'remittance', tx.remittance,
        'counterpartyName', tx.counterparty_name,
        'classification', tx.classification,
        'classificationNote', tx.classification_note,
        'resourceVersion', tx.resource_version::text
    ))
$$;
create table bank_transaction_classify_commands (
    organization_id uuid not null references organizations (id),
    idempotency_key text not null,
    bank_transaction_id uuid not null references bank_transactions (id),
    result_status integer not null,
    result_body jsonb not null,
    created_at timestamptz not null default now(),
    primary key (organization_id, idempotency_key)
);
do $$
declare tenant_table text;
begin
    foreach tenant_table in array array['bank_transaction_classify_commands']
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
