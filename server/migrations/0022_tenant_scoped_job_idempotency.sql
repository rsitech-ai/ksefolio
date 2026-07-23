-- Job idempotency belongs to one tenant. The historical global
-- (kind, idempotency_key) constraint allowed a cross-tenant conflict branch to
-- reassign an existing job's organization_id.

alter table jobs
    drop constraint if exists jobs_kind_idempotency_key_key;

alter table jobs
    add constraint jobs_organization_kind_idempotency_key_key
    unique (organization_id, kind, idempotency_key);
