-- Append-only audit trail (read via GET /v1/audit-events) plus durable
-- Idempotency-Key storage for dead-letter requeue (contract requires the header).

create table audit_events (
    sequence         bigint generated always as identity primary key,
    organization_id  uuid not null references organizations (id),
    occurred_at      timestamptz not null default now(),
    actor_user_id    uuid references users (id),
    action           text not null,
    resource_type    text not null,
    resource_id      text not null,
    detail           jsonb not null default '{}'::jsonb
);

create index audit_events_org_seq_idx on audit_events (organization_id, sequence);

-- Append-only: reject in-place mutation or deletion of audit history.
create or replace function reject_audit_mutation() returns trigger
language plpgsql as $$
begin
    raise exception 'audit_events is append-only';
end;
$$;

create trigger audit_events_no_update
    before update on audit_events
    for each row execute function reject_audit_mutation();

create trigger audit_events_no_delete
    before delete on audit_events
    for each row execute function reject_audit_mutation();

create table job_requeue_commands (
    organization_id  uuid not null references organizations (id),
    idempotency_key  text not null,
    job_id           uuid not null references jobs (id),
    result_status    integer not null,
    result_body      jsonb not null,
    created_at       timestamptz not null default now(),
    primary key (organization_id, idempotency_key)
);

create index job_requeue_commands_job_id_idx
    on job_requeue_commands (organization_id, job_id);

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array['audit_events', 'job_requeue_commands']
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
