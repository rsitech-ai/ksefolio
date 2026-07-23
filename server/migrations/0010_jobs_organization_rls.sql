-- Typed tenant column on jobs + FORCE RLS (org scope must not be JSON-only).
-- Worker claim/complete/fail uses SET LOCAL app.job_worker = 'on' (second policy).

alter table jobs
    add column organization_id uuid references organizations (id);

update jobs
   set organization_id = (payload->>'organizationId')::uuid
 where organization_id is null
   and payload ? 'organizationId'
   and (payload->>'organizationId') ~ '^[0-9a-fA-F-]{36}$';

-- Known org-scoped kinds must carry organization_id going forward.
alter table jobs
    add constraint jobs_org_scoped_kinds_require_org check (
        organization_id is not null
        or kind not in ('reconcile_org', 'bank_import.parse')
    );

create index jobs_org_state_idx on jobs (organization_id, state)
    where organization_id is not null;

alter table jobs enable row level security;
alter table jobs force row level security;

create policy tenant_isolation on jobs
    using (organization_id = current_setting('app.organization_id', true)::uuid)
    with check (organization_id = current_setting('app.organization_id', true)::uuid);

-- Global worker queue: claim/lease/complete across orgs when GUC is set.
create policy job_worker on jobs
    using (current_setting('app.job_worker', true) = 'on')
    with check (current_setting('app.job_worker', true) = 'on');
