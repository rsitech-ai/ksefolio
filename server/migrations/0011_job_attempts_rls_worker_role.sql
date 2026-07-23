-- Close ceilings from 0010:
-- 1) FORCE RLS on job_attempts (inherit org via jobs join)
-- 2) Replace app.job_worker GUC bypass with BYPASSRLS role ksefolio_worker
--
-- Worker claim/complete/fail uses SET LOCAL ROLE ksefolio_worker (see Db::worker_tx).
-- Dual-URL deploys may instead connect as ksefolio_worker LOGIN directly.
-- ksefolio_app is the non-bypass probe/API role (SET ROLE or future LOGIN).

alter table job_attempts enable row level security;
alter table job_attempts force row level security;

create policy tenant_isolation on job_attempts
    using (
        exists (
            select 1
              from jobs j
             where j.id = job_attempts.job_id
               and j.organization_id =
                   current_setting('app.organization_id', true)::uuid
        )
    )
    with check (
        exists (
            select 1
              from jobs j
             where j.id = job_attempts.job_id
               and j.organization_id =
                   current_setting('app.organization_id', true)::uuid
        )
    );

drop policy if exists job_worker on jobs;

do $$
begin
    if not exists (select 1 from pg_roles where rolname = 'ksefolio_worker') then
        -- NOLOGIN: community / single-URL path uses SET ROLE from the app login.
        -- Ops may later: ALTER ROLE ksefolio_worker LOGIN PASSWORD '...';
        create role ksefolio_worker nologin bypassrls;
    else
        alter role ksefolio_worker bypassrls;
    end if;

    if not exists (select 1 from pg_roles where rolname = 'ksefolio_app') then
        -- Non-bypass role for API tenancy (and for tests that must evaluate FORCE RLS
        -- even when the migrator login is a superuser).
        create role ksefolio_app nologin;
    end if;
end
$$;

grant usage on schema public to ksefolio_worker;
grant select, insert, update, delete on table jobs to ksefolio_worker;
grant select, insert, update, delete on table job_attempts to ksefolio_worker;

grant usage on schema public to ksefolio_app;
grant select on table jobs to ksefolio_app;
grant select on table job_attempts to ksefolio_app;

-- Allow the migrator / app login to SET ROLE (BYPASSRLS is not inherited).
grant ksefolio_worker to current_user;
grant ksefolio_app to current_user;
