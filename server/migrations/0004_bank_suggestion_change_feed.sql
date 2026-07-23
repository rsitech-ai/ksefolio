-- Bank transaction + reconciliation suggestion change feed (mirrors invoice triggers).
-- Clients apply resourceType bankTransaction / suggestion from /v1/client/changes.

alter table bank_transactions
    add column resource_version bigint not null default 1;

-- Client-shaped bank transaction payload (BankTransactionSummary).
create or replace function bank_transaction_json(tx bank_transactions) returns jsonb
language sql immutable as $$
    select jsonb_build_object(
        'id', tx.id::text,
        'organizationID', tx.organization_id::text,
        'bookingDate', tx.booking_date::text,
        'amount', jsonb_build_object(
            'amount', tx.amount::text, 'currency', tx.currency),
        'credit', tx.credit,
        'remittance', tx.remittance,
        'counterpartyName', tx.counterparty_name,
        'resourceVersion', tx.resource_version::text
    )
$$;

-- Client-shaped suggestion payload (ReconciliationSuggestion).
-- proposedAmount omitted: not stored on the row (optional on client).
create or replace function suggestion_json(sug reconciliation_suggestions) returns jsonb
language sql immutable as $$
    select jsonb_build_object(
        'id', sug.id::text,
        'organizationID', sug.organization_id::text,
        'bankTransactionID', sug.bank_transaction_id::text,
        'invoiceID', sug.invoice_id::text,
        'confidence', sug.confidence,
        'engineVersion', sug.engine_version,
        'features', sug.features,
        'resourceVersion', sug.resource_version::text
    )
$$;

create or replace function bump_bank_transaction_version() returns trigger
language plpgsql as $$
begin
    new.resource_version := old.resource_version + 1;
    return new;
end;
$$;

create or replace function record_bank_transaction_change() returns trigger
language plpgsql as $$
begin
    if tg_op = 'DELETE' then
        insert into change_log
            (organization_id, resource_type, resource_id, operation,
             resource_version, payload)
        values
            (old.organization_id, 'bankTransaction', old.id::text, 'delete',
             old.resource_version::text, null);
        perform pg_notify('ksef_changes', old.organization_id::text);
        return old;
    end if;
    insert into change_log
        (organization_id, resource_type, resource_id, operation,
         resource_version, payload)
    values
        (new.organization_id, 'bankTransaction', new.id::text, 'upsert',
         new.resource_version::text, bank_transaction_json(new));
    perform pg_notify('ksef_changes', new.organization_id::text);
    return new;
end;
$$;

create trigger bank_transactions_version_bump
    before update on bank_transactions
    for each row execute function bump_bank_transaction_version();

create trigger bank_transactions_change_log
    after insert or update or delete on bank_transactions
    for each row execute function record_bank_transaction_change();

create or replace function bump_suggestion_version() returns trigger
language plpgsql as $$
begin
    new.resource_version := old.resource_version + 1;
    return new;
end;
$$;

-- Pending → upsert payload; leave pending (confirm/reject/delete) → tombstone.
create or replace function record_suggestion_change() returns trigger
language plpgsql as $$
begin
    if tg_op = 'DELETE' then
        insert into change_log
            (organization_id, resource_type, resource_id, operation,
             resource_version, payload)
        values
            (old.organization_id, 'suggestion', old.id::text, 'delete',
             old.resource_version::text, null);
        perform pg_notify('ksef_changes', old.organization_id::text);
        return old;
    end if;
    if new.status <> 'pending' then
        insert into change_log
            (organization_id, resource_type, resource_id, operation,
             resource_version, payload)
        values
            (new.organization_id, 'suggestion', new.id::text, 'delete',
             new.resource_version::text, null);
        perform pg_notify('ksef_changes', new.organization_id::text);
        return new;
    end if;
    insert into change_log
        (organization_id, resource_type, resource_id, operation,
         resource_version, payload)
    values
        (new.organization_id, 'suggestion', new.id::text, 'upsert',
         new.resource_version::text, suggestion_json(new));
    perform pg_notify('ksef_changes', new.organization_id::text);
    return new;
end;
$$;

create trigger reconciliation_suggestions_version_bump
    before update on reconciliation_suggestions
    for each row execute function bump_suggestion_version();

create trigger reconciliation_suggestions_change_log
    after insert or update or delete on reconciliation_suggestions
    for each row execute function record_suggestion_change();
