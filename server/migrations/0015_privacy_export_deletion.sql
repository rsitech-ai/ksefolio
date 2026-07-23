-- Privacy inventory gaps: org data export jobs + user deletion requests (§21.2 / Apple §30).
-- Ceiling: deletion clears sessions/tokens only; org financial rows stay under legal hold.

create table data_exports (
    id                      uuid primary key default gen_random_uuid(),
    organization_id         uuid not null references organizations (id),
    requested_by_user_id    uuid not null references users (id),
    job_id                  uuid references jobs (id),
    status                  text not null check (status in
                              ('queued', 'running', 'completed', 'failed')),
    format                  text not null check (format in ('json', 'zip')),
    include_raw             boolean not null default false,
    download_token_hash     bytea,
    object_key              text,
    content_type            text,
    byte_length             bigint,
    sha256                  text,
    error_safe              text,
    invoice_count           integer not null default 0 check (invoice_count >= 0),
    settlement_count        integer not null default 0 check (settlement_count >= 0),
    created_at              timestamptz not null default now(),
    finished_at             timestamptz,
    expires_at              timestamptz
);

create index data_exports_org_created_idx
    on data_exports (organization_id, created_at desc, id desc);

create index data_exports_requester_created_idx
    on data_exports (requested_by_user_id, created_at desc);

create unique index data_exports_download_token_hash_uidx
    on data_exports (download_token_hash)
    where download_token_hash is not null;

create table data_export_commands (
    organization_id  uuid not null references organizations (id),
    idempotency_key  text not null,
    export_id        uuid not null references data_exports (id),
    result_status    integer not null,
    result_body      jsonb not null,
    created_at       timestamptz not null default now(),
    primary key (organization_id, idempotency_key)
);

-- User-scoped deletion requests (no org RLS). Operators process self-host queues.
create table deletion_requests (
    id                   uuid primary key default gen_random_uuid(),
    user_id              uuid not null references users (id),
    status               text not null check (status in
                           ('recorded', 'operator_review', 'completed', 'rejected')),
    legal_hold_note      text not null,
    operator_process     text not null default 'self_host_operator_review',
    detail               jsonb not null default '{}'::jsonb,
    created_at           timestamptz not null default now(),
    sessions_cleared_at  timestamptz
);

create index deletion_requests_user_created_idx
    on deletion_requests (user_id, created_at desc);

alter table jobs drop constraint if exists jobs_org_scoped_kinds_require_org;
alter table jobs add constraint jobs_org_scoped_kinds_require_org check (
    organization_id is not null
    or kind not in (
        'reconcile_org',
        'bank_import.parse',
        'ksef.sync',
        'org.export'
    )
);

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array[
        'data_exports',
        'data_export_commands'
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

-- Opaque download lookup uses SET LOCAL ROLE ksefolio_worker (BYPASSRLS).
grant select on table data_exports to ksefolio_worker;
