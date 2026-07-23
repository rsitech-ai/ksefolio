-- Idempotent per-target notification delivery and a bounded outbox terminal path.
--
-- Historical delivery rows are preserved exactly. Only rows written by the
-- idempotent v1 writer carry idempotency_key, so pre-existing duplicate audit
-- rows cannot make this additive migration fail.

alter table notification_deliveries
    drop constraint notification_deliveries_status_check,
    add constraint notification_deliveries_status_check check (
        status in ('pending', 'sent', 'failed', 'retryable', 'permanent')
    ),
    add column idempotency_key text,
    add column attempt_count integer not null default 1
        check (attempt_count > 0),
    add column updated_at timestamptz not null default now(),
    add column terminal_at timestamptz;

create unique index notification_deliveries_managed_target_idx
    on notification_deliveries
        (notification_event_id, device_session_id, provider)
    where idempotency_key is not null;

alter table outbox_events
    add column dead_lettered_at timestamptz,
    add column last_delivery_error text;

create index notification_outbox_claimable_idx
    on outbox_events (topic, claim_expires_at, created_at)
    where published_at is null and dead_lettered_at is null;
