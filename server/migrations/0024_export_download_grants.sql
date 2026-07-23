-- Export download paths are bearer-style capabilities. Persist only their
-- hashes, bind every grant to the requesting user, and allow concurrent status
-- polls to mint independent paths without invalidating one another.

create table data_export_download_grants (
    token_hash            bytea primary key,
    organization_id       uuid not null references organizations (id),
    export_id              uuid not null references data_exports (id) on delete cascade,
    requested_by_user_id  uuid not null references users (id),
    expires_at             timestamptz not null,
    created_at             timestamptz not null default now()
);

create index data_export_download_grants_export_idx
    on data_export_download_grants (organization_id, export_id, created_at desc);

create index data_export_download_grants_expiry_idx
    on data_export_download_grants (expires_at);

-- Version 15 kept one current hash directly on the export and paired it with a
-- plaintext path in command JSON. Grants replace both halves of that design.
alter table data_exports drop column download_token_hash;

alter table data_export_download_grants enable row level security;
alter table data_export_download_grants force row level security;

create policy tenant_isolation on data_export_download_grants
    using (
        organization_id =
        current_setting('app.organization_id', true)::uuid
    )
    with check (
        organization_id =
        current_setting('app.organization_id', true)::uuid
    );

-- Opaque download lookup uses SET LOCAL ROLE ksefolio_worker (BYPASSRLS).
grant select on table data_export_download_grants to ksefolio_worker;
