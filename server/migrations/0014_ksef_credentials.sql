-- KSeF credential metadata only (design §13). Private keys never enter this table.

create table ksef_credentials (
    id                       uuid primary key default gen_random_uuid(),
    organization_id          uuid not null references organizations (id),
    certificate_serial       text not null,
    certificate_fingerprint  text not null,
    subject                  text not null,
    valid_from               timestamptz not null,
    valid_until              timestamptz not null,
    provider_kind            text not null check (provider_kind in
                               ('memory_test', 'local_encrypted', 'pkcs11', 'cloud_kms')),
    provider_key_reference   text not null,
    status                   text not null check (status in
                               ('active', 'rotated', 'revoked')),
    created_at               timestamptz not null default now(),
    rotated_at               timestamptz,
    revoked_at               timestamptz,
    check (valid_until > valid_from),
    check (status <> 'rotated' or rotated_at is not null),
    check (status <> 'revoked' or revoked_at is not null)
);

create index ksef_credentials_org_status_idx
    on ksef_credentials (organization_id, status);

create index ksef_credentials_org_valid_until_idx
    on ksef_credentials (organization_id, valid_until)
    where status = 'active';

create unique index ksef_credentials_org_active_fingerprint_uidx
    on ksef_credentials (organization_id, certificate_fingerprint)
    where status = 'active';

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array['ksef_credentials']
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
