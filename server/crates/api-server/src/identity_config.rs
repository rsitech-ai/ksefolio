//! Identity configuration: generic OIDC and optional development identity mode.
//!
//! Secrets come from the environment and are never logged. Development identity
//! refuses to start when `KSEFOLIO_ENV_PROFILE=production`.

use std::collections::HashSet;

#[derive(Debug, Clone)]
pub struct IdentityConfig {
    pub profile: EnvProfile,
    pub public_base_url: String,
    pub redirect_uris: HashSet<String>,
    pub oidc: Option<OidcProviderConfig>,
    pub dev_identity: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EnvProfile {
    Development,
    Production,
}

#[derive(Debug, Clone)]
pub struct OidcProviderConfig {
    /// Discovery / back-channel issuer (e.g. `http://keycloak:8080/realms/…`).
    pub issuer: String,
    /// Extra accepted `iss` values (front-channel hostnames, localhost aliases).
    pub issuer_aliases: Vec<String>,
    pub client_id: String,
    pub client_secret: String,
}

impl OidcProviderConfig {
    /// Issuers accepted on id_token `iss` (configured issuer, aliases, optional discovery issuer).
    pub fn accepted_issuers(&self, discovery_issuer: Option<&str>) -> Vec<String> {
        let mut out = Vec::with_capacity(2 + self.issuer_aliases.len());
        out.push(self.issuer.clone());
        for alias in &self.issuer_aliases {
            let norm = alias.trim_end_matches('/');
            if !out.iter().any(|i| i.trim_end_matches('/') == norm) {
                out.push(alias.trim_end_matches('/').to_string());
            }
        }
        if let Some(disc) = discovery_issuer {
            let norm = disc.trim_end_matches('/');
            if !out.iter().any(|i| i.trim_end_matches('/') == norm) {
                out.push(norm.to_string());
            }
        }
        out
    }
}

#[derive(Debug, thiserror::Error)]
pub enum IdentityConfigError {
    #[error("{0}")]
    Invalid(String),
}

impl IdentityConfig {
    /// Loads identity settings from the environment.
    ///
    /// | Variable | Role |
    /// | --- | --- |
    /// | `KSEFOLIO_ENV_PROFILE` | `development` (default) or `production` |
    /// | `KSEFOLIO_PUBLIC_BASE_URL` | Public API origin used for IdP callback |
    /// | `KSEFOLIO_OIDC_ISSUER` | OIDC issuer URL (enables provider mode) |
    /// | `KSEFOLIO_OIDC_ISSUER_ALIASES` | Extra accepted `iss` hosts (comma-separated) |
    /// | `KSEFOLIO_OIDC_CLIENT_ID` | Confidential client id |
    /// | `KSEFOLIO_OIDC_CLIENT_SECRET` | Confidential client secret |
    /// | `KSEFOLIO_OIDC_REDIRECT_URIS` | Comma-separated app redirect allowlist |
    /// | `KSEFOLIO_DEV_IDENTITY` | `true` enables local IdP substitute |
    pub fn from_env() -> Result<Self, IdentityConfigError> {
        let profile = match std::env::var("KSEFOLIO_ENV_PROFILE")
            .unwrap_or_else(|_| "development".into())
            .to_ascii_lowercase()
            .as_str()
        {
            "production" | "prod" => EnvProfile::Production,
            "development" | "dev" | "" => EnvProfile::Development,
            other => {
                return Err(IdentityConfigError::Invalid(format!(
                    "unknown KSEFOLIO_ENV_PROFILE={other}"
                )))
            }
        };

        let dev_identity = matches!(
            std::env::var("KSEFOLIO_DEV_IDENTITY")
                .unwrap_or_default()
                .to_ascii_lowercase()
                .as_str(),
            "1" | "true" | "yes"
        );

        if profile == EnvProfile::Production && dev_identity {
            return Err(IdentityConfigError::Invalid(
                "KSEFOLIO_DEV_IDENTITY cannot be enabled when KSEFOLIO_ENV_PROFILE=production"
                    .into(),
            ));
        }

        let public_base_url = std::env::var("KSEFOLIO_PUBLIC_BASE_URL")
            .unwrap_or_else(|_| "http://127.0.0.1:8080".into())
            .trim_end_matches('/')
            .to_string();

        let redirect_uris = std::env::var("KSEFOLIO_OIDC_REDIRECT_URIS")
            .unwrap_or_else(|_| "ksef://auth/callback,http://127.0.0.1/auth/callback".into())
            .split(',')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .collect::<HashSet<_>>();

        let oidc = match std::env::var("KSEFOLIO_OIDC_ISSUER") {
            Ok(issuer) if !issuer.trim().is_empty() => {
                let client_id = std::env::var("KSEFOLIO_OIDC_CLIENT_ID").map_err(|_| {
                    IdentityConfigError::Invalid(
                        "KSEFOLIO_OIDC_CLIENT_ID is required when OIDC issuer is set".into(),
                    )
                })?;
                let client_secret = std::env::var("KSEFOLIO_OIDC_CLIENT_SECRET").map_err(|_| {
                    IdentityConfigError::Invalid(
                        "KSEFOLIO_OIDC_CLIENT_SECRET is required when OIDC issuer is set".into(),
                    )
                })?;
                let issuer_aliases = std::env::var("KSEFOLIO_OIDC_ISSUER_ALIASES")
                    .unwrap_or_default()
                    .split(',')
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(|s| s.trim_end_matches('/').to_string())
                    .collect();
                Some(OidcProviderConfig {
                    issuer: issuer.trim_end_matches('/').to_string(),
                    issuer_aliases,
                    client_id,
                    client_secret,
                })
            }
            _ => None,
        };

        if profile == EnvProfile::Production && oidc.is_none() && !dev_identity {
            // Production may still rely on enrollment bootstrap; OIDC is optional
            // until an issuer is configured. No error.
        }

        Ok(Self {
            profile,
            public_base_url,
            redirect_uris,
            oidc,
            dev_identity,
        })
    }

    /// Test / enrollment-only defaults: no IdP, no dev identity.
    pub fn disabled() -> Self {
        Self {
            profile: EnvProfile::Development,
            public_base_url: "http://127.0.0.1:8080".into(),
            redirect_uris: HashSet::from([
                "ksef://auth/callback".into(),
                "http://127.0.0.1/auth/callback".into(),
            ]),
            oidc: None,
            dev_identity: false,
        }
    }

    /// Development identity for integration tests.
    pub fn for_dev_tests() -> Self {
        Self {
            profile: EnvProfile::Development,
            public_base_url: "http://127.0.0.1:8080".into(),
            redirect_uris: HashSet::from([
                "ksef://auth/callback".into(),
                "http://127.0.0.1/auth/callback".into(),
            ]),
            oidc: None,
            dev_identity: true,
        }
    }

    pub fn callback_url(&self) -> String {
        format!("{}/v1/auth/callback", self.public_base_url)
    }

    pub fn allows_redirect(&self, uri: &str) -> bool {
        self.redirect_uris.contains(uri)
    }

    pub fn auth_configured(&self) -> bool {
        self.oidc.is_some() || self.dev_identity
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn production_refuses_dev_identity() {
        // ponytail: env mutation is process-global; this test is the only one
        // that sets these keys. Upgrade: scoped env fixture crate if more land.
        std::env::set_var("KSEFOLIO_ENV_PROFILE", "production");
        std::env::set_var("KSEFOLIO_DEV_IDENTITY", "true");
        let err = IdentityConfig::from_env().unwrap_err();
        assert!(err.to_string().contains("DEV_IDENTITY"));
        std::env::remove_var("KSEFOLIO_ENV_PROFILE");
        std::env::remove_var("KSEFOLIO_DEV_IDENTITY");
    }
}
