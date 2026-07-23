-- Job retry scheduling (run_after) + attempt history for dead-letter diagnostics.

alter table jobs
    add column run_after timestamptz not null default now(),
    add column last_error text;

-- Prefer due pending/retry rows; expired leases stay recoverable.
drop index if exists jobs_claim_idx;
create index jobs_claim_idx on jobs (state, run_after, created_at);

create table job_attempts (
    id           uuid primary key default gen_random_uuid(),
    job_id       uuid not null references jobs (id) on delete cascade,
    attempt      integer not null check (attempt > 0),
    worker_id    text,
    started_at   timestamptz not null default now(),
    finished_at  timestamptz,
    success      boolean,
    error_safe   text,
    unique (job_id, attempt)
);

create index job_attempts_job_id_idx on job_attempts (job_id, attempt);
