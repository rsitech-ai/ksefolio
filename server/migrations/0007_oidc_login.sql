-- OIDC Authorization Code + PKCE: pending logins and one-time app codes.

create table oidc_login_requests (
    id                    uuid primary key default gen_random_uuid(),
    client_state          text not null,
    code_challenge        text not null,
    code_challenge_method text not null check (code_challenge_method = 'S256'),
    redirect_uri          text not null,
    nonce                 text,
    platform              text not null check (platform in ('ios', 'macos')),
    created_at            timestamptz not null default now(),
    expires_at            timestamptz not null,
    completed_at          timestamptz,
    user_id               uuid references users (id)
);

create index oidc_login_requests_expires_idx on oidc_login_requests (expires_at);

-- One-time application authorization codes returned to the native client.
create table oidc_app_codes (
    code_hash        bytea primary key,
    login_request_id uuid not null references oidc_login_requests (id),
    user_id          uuid not null references users (id),
    redirect_uri     text not null,
    code_challenge   text not null,
    platform         text not null check (platform in ('ios', 'macos')),
    expires_at       timestamptz not null,
    used_at          timestamptz,
    created_at       timestamptz not null default now()
);

create index oidc_app_codes_expires_idx on oidc_app_codes (expires_at);
