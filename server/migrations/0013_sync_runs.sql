-- Sync run history for Operations (/v1/sync-runs) + org-scoped ksef.sync jobs.
-- Checkpoints (ksef_sync_checkpoints) already exist from 0002; add list index.

create index if not exists ksef_sync_checkpoints_org_updated_idx
    on ksef_sync_checkpoints (organization_id, updated_at desc);

create table sync_runs (
    id                       uuid primary key default gen_random_uuid(),
    organization_id          uuid not null references organizations (id),
    job_id                   uuid references jobs (id),
    status                   text not null check (status in
                               ('queued', 'running', 'completed', 'failed', 'skipped')),
    started_at               timestamptz not null default now(),
    finished_at              timestamptz,
    hwm_after                timestamptz,
    error_quarantine_count   integer not null default 0
                               check (error_quarantine_count >= 0),
    skip_reason              text,
    detail                   jsonb not null default '{}'::jsonb,
    created_at               timestamptz not null default now()
);

create index sync_runs_org_started_idx
    on sync_runs (organization_id, started_at desc, id desc);

create table sync_run_commands (
    organization_id  uuid not null references organizations (id),
    idempotency_key  text not null,
    sync_run_id      uuid not null references sync_runs (id),
    result_status    integer not null,
    result_body      jsonb not null,
    created_at       timestamptz not null default now(),
    primary key (organization_id, idempotency_key)
);

-- ksef.sync is org-scoped like reconcile_org / bank_import.parse.
alter table jobs drop constraint if exists jobs_org_scoped_kinds_require_org;
alter table jobs add constraint jobs_org_scoped_kinds_require_org check (
    organization_id is not null
    or kind not in ('reconcile_org', 'bank_import.parse', 'ksef.sync')
);

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array[
        'sync_runs',
        'sync_run_commands'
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
