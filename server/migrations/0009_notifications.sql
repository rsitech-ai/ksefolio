-- Privacy-minimized notification events and delivery records.
-- APNs / push envelopes carry opaque event IDs only (never financial fields).

create table notification_events (
    id               uuid primary key default gen_random_uuid(),
    organization_id  uuid not null references organizations (id),
    category         text not null,
    route_token      text not null,
    created_at       timestamptz not null default now(),
    -- Server-side detail only; never copied into APNs payloads.
    detail           jsonb not null default '{}'::jsonb
);
create index notification_events_org_id_idx on notification_events (organization_id, id);

create table notification_deliveries (
    id                      uuid primary key default gen_random_uuid(),
    notification_event_id   uuid not null references notification_events (id),
    organization_id         uuid not null references organizations (id),
    device_session_id       uuid not null references device_sessions (id),
    provider                text not null,
    status                  text not null check (status in
                              ('pending', 'sent', 'failed')),
    created_at              timestamptz not null default now(),
    sent_at                 timestamptz,
    last_error              text
);
create index notification_deliveries_pending_idx
    on notification_deliveries (status, created_at)
    where status = 'pending';

do $$
declare tenant_table text;
begin
    foreach tenant_table in array array[
        'notification_events',
        'notification_deliveries'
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
