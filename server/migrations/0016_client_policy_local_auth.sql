-- Org ceiling for LocalAuthentication on high-risk client actions (§§9.4, 29.3).
-- Default true: force device-owner auth; false allows per-user Settings opt-out.

alter table client_policies
    add column require_local_auth_for_sensitive_actions boolean not null default true;
