//! OIDC discovery, JWKS, and token/userinfo HTTP. Redirects are never followed (SSRF).

use chrono::{Duration as ChronoDuration, Utc};
use p256::ecdsa::signature::Verifier as _;
use p256::ecdsa::{Signature as EcdsaSignature, VerifyingKey as EcdsaVerifyingKey};
use p256::EncodedPoint;
use rsa::pss::Pss;
use rsa::{BigUint, Pkcs1v15Sign, RsaPublicKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::RwLock;

use crate::identity_config::{IdentityConfig, OidcProviderConfig};

/// Discovery document cache TTL (and JWKS refresh bound).
const DISCOVERY_TTL: Duration = Duration::from_secs(3600);
/// Allowed clock skew seconds when checking JWT `exp` (also reported by doctor).
pub const CLOCK_SKEW_SECONDS: i64 = 60;
/// Allowed clock skew when checking `exp`.
const CLOCK_SKEW: ChronoDuration = ChronoDuration::seconds(CLOCK_SKEW_SECONDS);

#[derive(Debug, Clone, Deserialize)]
pub struct DiscoveryDocument {
    pub issuer: String,
    pub authorization_endpoint: String,
    pub token_endpoint: String,
    pub jwks_uri: String,
    pub userinfo_endpoint: Option<String>,
}

#[derive(Debug, Clone)]
struct CachedDiscovery {
    /// Issuer URL used to fetch (may differ from `doc.issuer` under dual-issuer).
    requested_issuer: String,
    doc: DiscoveryDocument,
    fetched_at: Instant,
}

#[derive(Debug, Clone)]
struct CachedJwks {
    uri: String,
    keys: Vec<Jwk>,
    fetched_at: Instant,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
struct JwksDocument {
    keys: Vec<Jwk>,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
struct Jwk {
    #[serde(default)]
    kid: Option<String>,
    kty: String,
    #[serde(default)]
    alg: Option<String>,
    #[serde(default)]
    r#use: Option<String>,
    #[serde(default)]
    n: Option<String>,
    #[serde(default)]
    e: Option<String>,
    #[serde(default)]
    crv: Option<String>,
    #[serde(default)]
    x: Option<String>,
    #[serde(default)]
    y: Option<String>,
}

#[derive(Debug, Deserialize)]
struct TokenResponse {
    access_token: String,
    #[serde(default)]
    id_token: Option<String>,
    #[serde(default)]
    token_type: Option<String>,
}

#[derive(Debug, Deserialize)]
struct UserInfo {
    sub: String,
    #[serde(default)]
    name: Option<String>,
    #[serde(default)]
    email: Option<String>,
    #[serde(default)]
    preferred_username: Option<String>,
}

#[derive(Debug, thiserror::Error)]
pub enum OidcError {
    #[error("oidc http: {0}")]
    Http(String),
    #[error("oidc redirect refused (SSRF guard)")]
    RedirectRefused,
    #[error("oidc response: {0}")]
    Response(String),
    #[error("oidc not configured")]
    NotConfigured,
    #[error("oidc id_token: {0}")]
    IdToken(String),
}

impl OidcError {
    fn is_jwks_kid_miss(&self) -> bool {
        matches!(self, Self::IdToken(msg) if msg.starts_with("JWKS missing kid "))
    }
}

#[derive(Clone)]
pub struct OidcClient {
    http: reqwest::Client,
    discovery: Arc<RwLock<Option<CachedDiscovery>>>,
    jwks: Arc<RwLock<Option<CachedJwks>>>,
}

impl OidcClient {
    pub fn new() -> Self {
        let http = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .timeout(Duration::from_secs(15))
            .build()
            .expect("reqwest client");
        Self {
            http,
            discovery: Arc::new(RwLock::new(None)),
            jwks: Arc::new(RwLock::new(None)),
        }
    }

    pub async fn discover(&self, issuer: &str) -> Result<DiscoveryDocument, OidcError> {
        let issuer_norm = issuer.trim_end_matches('/');
        if let Some(cached) = self.discovery.read().await.as_ref() {
            if cached.fetched_at.elapsed() < DISCOVERY_TTL
                && cached.requested_issuer.trim_end_matches('/') == issuer_norm
            {
                return Ok(cached.doc.clone());
            }
        }

        let url = format!("{issuer_norm}/.well-known/openid-configuration");
        let response = self
            .http
            .get(&url)
            .send()
            .await
            .map_err(|e| OidcError::Http(e.to_string()))?;

        if response.status().is_redirection() {
            return Err(OidcError::RedirectRefused);
        }
        if !response.status().is_success() {
            return Err(OidcError::Http(format!(
                "discovery status {}",
                response.status()
            )));
        }

        let doc: DiscoveryDocument = response
            .json()
            .await
            .map_err(|e| OidcError::Response(e.to_string()))?;
        if doc.jwks_uri.trim().is_empty() {
            return Err(OidcError::Response("discovery missing jwks_uri".into()));
        }
        *self.discovery.write().await = Some(CachedDiscovery {
            requested_issuer: issuer_norm.to_string(),
            doc: doc.clone(),
            fetched_at: Instant::now(),
        });
        Ok(doc)
    }

    pub async fn exchange_code(
        &self,
        provider: &OidcProviderConfig,
        discovery: &DiscoveryDocument,
        code: &str,
        redirect_uri: &str,
    ) -> Result<(String, Option<String>), OidcError> {
        let response = self
            .http
            .post(&discovery.token_endpoint)
            .form(&[
                ("grant_type", "authorization_code"),
                ("code", code),
                ("redirect_uri", redirect_uri),
                ("client_id", provider.client_id.as_str()),
                ("client_secret", provider.client_secret.as_str()),
            ])
            .send()
            .await
            .map_err(|e| OidcError::Http(e.to_string()))?;

        if response.status().is_redirection() {
            return Err(OidcError::RedirectRefused);
        }
        if !response.status().is_success() {
            let status = response.status();
            let body = response.text().await.unwrap_or_default();
            return Err(OidcError::Http(format!("token {status}: {body}")));
        }

        let token: TokenResponse = response
            .json()
            .await
            .map_err(|e| OidcError::Response(e.to_string()))?;
        let _ = token.token_type;
        Ok((token.access_token, token.id_token))
    }

    /// Resolves the end-user subject via userinfo (preferred). Falls back to a
    /// JWKS-verified id_token when userinfo is absent or fails.
    pub async fn resolve_subject(
        &self,
        provider: &OidcProviderConfig,
        discovery: &DiscoveryDocument,
        access_token: &str,
        id_token: Option<&str>,
        expected_nonce: Option<&str>,
    ) -> Result<ResolvedIdentity, OidcError> {
        if let Some(userinfo_url) = &discovery.userinfo_endpoint {
            let response = self
                .http
                .get(userinfo_url)
                .bearer_auth(access_token)
                .send()
                .await
                .map_err(|e| OidcError::Http(e.to_string()))?;
            if response.status().is_redirection() {
                return Err(OidcError::RedirectRefused);
            }
            if response.status().is_success() {
                let info: UserInfo = response
                    .json()
                    .await
                    .map_err(|e| OidcError::Response(e.to_string()))?;
                return Ok(ResolvedIdentity {
                    subject: info.sub,
                    display_name: info
                        .name
                        .or_else(|| info.preferred_username.clone())
                        .or_else(|| info.email.clone())
                        .unwrap_or_else(|| "OIDC user".into()),
                    email: info.email,
                });
            }
        }

        let id_token = id_token
            .ok_or_else(|| OidcError::Response("no userinfo endpoint and no id_token".into()))?;
        let accepted = provider.accepted_issuers(Some(discovery.issuer.as_str()));
        let claims = self
            .verify_id_token_refreshing_jwks(
                &discovery.jwks_uri,
                id_token,
                &accepted,
                &provider.client_id,
                expected_nonce,
            )
            .await?;
        let sub = claims
            .get("sub")
            .and_then(|v| v.as_str())
            .ok_or_else(|| OidcError::IdToken("id_token missing sub".into()))?
            .to_string();
        let display_name = claims
            .get("name")
            .or_else(|| claims.get("preferred_username"))
            .or_else(|| claims.get("email"))
            .and_then(|v| v.as_str())
            .unwrap_or("OIDC user")
            .to_string();
        let email = claims
            .get("email")
            .and_then(|v| v.as_str())
            .map(str::to_string);
        Ok(ResolvedIdentity {
            subject: sub,
            display_name,
            email,
        })
    }

    /// Verifies id_token against JWKS; on kid miss, force-refreshes JWKS once.
    async fn verify_id_token_refreshing_jwks(
        &self,
        jwks_uri: &str,
        id_token: &str,
        accepted_issuers: &[String],
        expected_audience: &str,
        expected_nonce: Option<&str>,
    ) -> Result<serde_json::Value, OidcError> {
        let keys = self.jwks_keys(jwks_uri, false).await?;
        match verify_id_token(
            id_token,
            &keys,
            accepted_issuers,
            expected_audience,
            expected_nonce,
        ) {
            Ok(claims) => Ok(claims),
            Err(err) if err.is_jwks_kid_miss() => {
                let keys = self.jwks_keys(jwks_uri, true).await?;
                verify_id_token(
                    id_token,
                    &keys,
                    accepted_issuers,
                    expected_audience,
                    expected_nonce,
                )
            }
            Err(err) => Err(err),
        }
    }

    async fn jwks_keys(&self, jwks_uri: &str, force_refresh: bool) -> Result<Vec<Jwk>, OidcError> {
        if !force_refresh {
            if let Some(cached) = self.jwks.read().await.as_ref() {
                if cached.uri == jwks_uri && cached.fetched_at.elapsed() < DISCOVERY_TTL {
                    return Ok(cached.keys.clone());
                }
            }
        }

        let response = self
            .http
            .get(jwks_uri)
            .send()
            .await
            .map_err(|e| OidcError::Http(e.to_string()))?;
        if response.status().is_redirection() {
            return Err(OidcError::RedirectRefused);
        }
        if !response.status().is_success() {
            return Err(OidcError::Http(format!(
                "jwks status {}",
                response.status()
            )));
        }
        let doc: JwksDocument = response
            .json()
            .await
            .map_err(|e| OidcError::Response(e.to_string()))?;
        *self.jwks.write().await = Some(CachedJwks {
            uri: jwks_uri.to_string(),
            keys: doc.keys.clone(),
            fetched_at: Instant::now(),
        });
        Ok(doc.keys)
    }
}

impl Default for OidcClient {
    fn default() -> Self {
        Self::new()
    }
}

#[derive(Debug, Clone)]
pub struct ResolvedIdentity {
    pub subject: String,
    pub display_name: String,
    pub email: Option<String>,
}

/// Verifies an OIDC id_token (RS256 / PS256 / ES256) against JWKS and claims.
fn verify_id_token(
    token: &str,
    keys: &[Jwk],
    accepted_issuers: &[String],
    expected_audience: &str,
    expected_nonce: Option<&str>,
) -> Result<serde_json::Value, OidcError> {
    let (header_b64, payload_b64, sig_b64) = split_jwt(token)?;
    let header: serde_json::Value = decode_b64_json(header_b64)?;
    let alg = header
        .get("alg")
        .and_then(|v| v.as_str())
        .ok_or_else(|| OidcError::IdToken("id_token header missing alg".into()))?;
    if !matches!(alg, "RS256" | "PS256" | "ES256") {
        return Err(OidcError::IdToken(format!(
            "unsupported id_token alg {alg} (RS256, PS256, or ES256 required)"
        )));
    }
    let kid = header.get("kid").and_then(|v| v.as_str());

    let signing_input = format!("{header_b64}.{payload_b64}");
    let signature = b64url_decode(sig_b64)
        .map_err(|e| OidcError::IdToken(format!("id_token signature: {e}")))?;

    let jwk = select_jwk(keys, kid, alg)?;
    verify_signature(alg, jwk, signing_input.as_bytes(), &signature)?;

    let claims: serde_json::Value = decode_b64_json(payload_b64)?;
    validate_claims(&claims, accepted_issuers, expected_audience, expected_nonce)?;
    Ok(claims)
}

fn verify_signature(
    alg: &str,
    jwk: &Jwk,
    signing_input: &[u8],
    signature: &[u8],
) -> Result<(), OidcError> {
    match alg {
        "RS256" => {
            let public_key = rsa_public_from_jwk(jwk)?;
            let digest = Sha256::digest(signing_input);
            public_key
                .verify(Pkcs1v15Sign::new::<Sha256>(), &digest, signature)
                .map_err(|_| OidcError::IdToken("id_token signature verification failed".into()))
        }
        "PS256" => {
            let public_key = rsa_public_from_jwk(jwk)?;
            let digest = Sha256::digest(signing_input);
            public_key
                .verify(Pss::new::<Sha256>(), &digest, signature)
                .map_err(|_| OidcError::IdToken("id_token signature verification failed".into()))
        }
        "ES256" => {
            let verifying_key = ecdsa_verifying_key_from_jwk(jwk)?;
            let sig = EcdsaSignature::from_slice(signature)
                .map_err(|_| OidcError::IdToken("id_token ES256 signature malformed".into()))?;
            verifying_key
                .verify(signing_input, &sig)
                .map_err(|_| OidcError::IdToken("id_token signature verification failed".into()))
        }
        _ => Err(OidcError::IdToken(format!(
            "unsupported id_token alg {alg}"
        ))),
    }
}

fn select_jwk<'a>(keys: &'a [Jwk], kid: Option<&str>, alg: &str) -> Result<&'a Jwk, OidcError> {
    let kty = match alg {
        "RS256" | "PS256" => "RSA",
        "ES256" => "EC",
        _ => {
            return Err(OidcError::IdToken(format!(
                "unsupported id_token alg {alg}"
            )))
        }
    };
    let candidates: Vec<&Jwk> = keys
        .iter()
        .filter(|k| k.kty == kty)
        .filter(|k| k.r#use.as_deref().map(|u| u == "sig").unwrap_or(true))
        .filter(|k| k.alg.as_deref().map(|a| a == alg).unwrap_or(true))
        .filter(|k| {
            if kty == "EC" {
                k.crv.as_deref().map(|c| c == "P-256").unwrap_or(true)
            } else {
                true
            }
        })
        .collect();
    if candidates.is_empty() {
        return Err(OidcError::IdToken(format!(
            "JWKS has no usable {alg} signing key"
        )));
    }
    if let Some(kid) = kid {
        return candidates
            .into_iter()
            .find(|k| k.kid.as_deref() == Some(kid))
            .ok_or_else(|| OidcError::IdToken(format!("JWKS missing kid {kid}")));
    }
    if candidates.len() == 1 {
        return Ok(candidates[0]);
    }
    Err(OidcError::IdToken(
        "id_token missing kid and JWKS has multiple signing keys".into(),
    ))
}

fn rsa_public_from_jwk(jwk: &Jwk) -> Result<RsaPublicKey, OidcError> {
    let n = jwk
        .n
        .as_deref()
        .ok_or_else(|| OidcError::IdToken("JWK missing n".into()))?;
    let e = jwk
        .e
        .as_deref()
        .ok_or_else(|| OidcError::IdToken("JWK missing e".into()))?;
    let n_bytes = b64url_decode(n).map_err(|err| OidcError::IdToken(format!("JWK n: {err}")))?;
    let e_bytes = b64url_decode(e).map_err(|err| OidcError::IdToken(format!("JWK e: {err}")))?;
    RsaPublicKey::new(
        BigUint::from_bytes_be(&n_bytes),
        BigUint::from_bytes_be(&e_bytes),
    )
    .map_err(|err| OidcError::IdToken(format!("invalid RSA JWK: {err}")))
}

fn ecdsa_verifying_key_from_jwk(jwk: &Jwk) -> Result<EcdsaVerifyingKey, OidcError> {
    let x = jwk
        .x
        .as_deref()
        .ok_or_else(|| OidcError::IdToken("JWK missing x".into()))?;
    let y = jwk
        .y
        .as_deref()
        .ok_or_else(|| OidcError::IdToken("JWK missing y".into()))?;
    let x_bytes = b64url_decode(x).map_err(|err| OidcError::IdToken(format!("JWK x: {err}")))?;
    let y_bytes = b64url_decode(y).map_err(|err| OidcError::IdToken(format!("JWK y: {err}")))?;
    if x_bytes.len() != 32 || y_bytes.len() != 32 {
        return Err(OidcError::IdToken(
            "JWK x/y must be 32 bytes for P-256".into(),
        ));
    }
    let mut point = [0u8; 65];
    point[0] = 0x04;
    point[1..33].copy_from_slice(&x_bytes);
    point[33..65].copy_from_slice(&y_bytes);
    let encoded = EncodedPoint::from_bytes(point)
        .map_err(|err| OidcError::IdToken(format!("invalid EC point: {err}")))?;
    EcdsaVerifyingKey::from_encoded_point(&encoded)
        .map_err(|_| OidcError::IdToken("invalid EC JWK".into()))
}

fn validate_claims(
    claims: &serde_json::Value,
    accepted_issuers: &[String],
    expected_audience: &str,
    expected_nonce: Option<&str>,
) -> Result<(), OidcError> {
    let iss = claims
        .get("iss")
        .and_then(|v| v.as_str())
        .ok_or_else(|| OidcError::IdToken("id_token missing iss".into()))?;
    let iss_norm = iss.trim_end_matches('/');
    let iss_ok = accepted_issuers
        .iter()
        .any(|expected| expected.trim_end_matches('/') == iss_norm);
    if !iss_ok {
        return Err(OidcError::IdToken(format!(
            "id_token iss mismatch: got {iss}"
        )));
    }

    if !audience_matches(claims.get("aud"), expected_audience) {
        return Err(OidcError::IdToken("id_token aud mismatch".into()));
    }

    let exp = claims
        .get("exp")
        .and_then(|v| v.as_i64())
        .ok_or_else(|| OidcError::IdToken("id_token missing exp".into()))?;
    let now = Utc::now().timestamp();
    if exp + CLOCK_SKEW.num_seconds() < now {
        return Err(OidcError::IdToken("id_token expired".into()));
    }

    if let Some(expected) = expected_nonce {
        let nonce = claims
            .get("nonce")
            .and_then(|v| v.as_str())
            .ok_or_else(|| OidcError::IdToken("id_token missing nonce".into()))?;
        if nonce != expected {
            return Err(OidcError::IdToken("id_token nonce mismatch".into()));
        }
    }
    Ok(())
}

fn audience_matches(aud: Option<&serde_json::Value>, expected: &str) -> bool {
    match aud {
        Some(serde_json::Value::String(s)) => s == expected,
        Some(serde_json::Value::Array(items)) => items.iter().any(|v| v.as_str() == Some(expected)),
        _ => false,
    }
}

fn split_jwt(token: &str) -> Result<(&str, &str, &str), OidcError> {
    let mut parts = token.split('.');
    let header = parts
        .next()
        .ok_or_else(|| OidcError::IdToken("malformed id_token".into()))?;
    let payload = parts
        .next()
        .ok_or_else(|| OidcError::IdToken("malformed id_token".into()))?;
    let sig = parts
        .next()
        .ok_or_else(|| OidcError::IdToken("malformed id_token".into()))?;
    if parts.next().is_some() || header.is_empty() || payload.is_empty() || sig.is_empty() {
        return Err(OidcError::IdToken("malformed id_token".into()));
    }
    Ok((header, payload, sig))
}

fn decode_b64_json(segment: &str) -> Result<serde_json::Value, OidcError> {
    let bytes =
        b64url_decode(segment).map_err(|e| OidcError::IdToken(format!("jwt segment: {e}")))?;
    serde_json::from_slice(&bytes).map_err(|e| OidcError::IdToken(e.to_string()))
}

fn b64url_decode(input: &str) -> Result<Vec<u8>, String> {
    use base64::engine::general_purpose::{URL_SAFE, URL_SAFE_NO_PAD};
    use base64::Engine;
    URL_SAFE_NO_PAD
        .decode(input)
        .or_else(|_| URL_SAFE.decode(input))
        .map_err(|e| e.to_string())
}

#[allow(dead_code)] // used from #[cfg(test)] helpers
fn b64url_encode(bytes: &[u8]) -> String {
    use base64::engine::general_purpose::URL_SAFE_NO_PAD;
    use base64::Engine;
    URL_SAFE_NO_PAD.encode(bytes)
}

/// Builds the upstream authorize URL for a confidential client + PKCE passthrough.
pub fn build_provider_authorize_url(
    discovery: &DiscoveryDocument,
    provider: &OidcProviderConfig,
    config: &IdentityConfig,
    login_id: uuid::Uuid,
    code_challenge: &str,
    nonce: Option<&str>,
) -> String {
    let mut url = reqwest::Url::parse(&discovery.authorization_endpoint)
        .expect("authorization_endpoint from discovery");
    {
        let mut q = url.query_pairs_mut();
        q.append_pair("response_type", "code");
        q.append_pair("client_id", &provider.client_id);
        q.append_pair("redirect_uri", &config.callback_url());
        q.append_pair("scope", "openid profile email");
        q.append_pair("state", &login_id.to_string());
        q.append_pair("code_challenge", code_challenge);
        q.append_pair("code_challenge_method", "S256");
        if let Some(nonce) = nonce {
            q.append_pair("nonce", nonce);
        }
    }
    url.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::routing::get;
    use axum::{Json, Router};
    use p256::ecdsa::signature::Signer;
    use p256::ecdsa::SigningKey;
    use rsa::traits::PublicKeyParts;
    use rsa::{Pkcs1v15Sign, RsaPrivateKey};
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;

    fn issuers(primary: &str) -> Vec<String> {
        vec![primary.to_string()]
    }

    fn test_keypair() -> (RsaPrivateKey, Jwk) {
        // ponytail: 1024-bit keys for unit-test speed only; production IdPs use >=2048.
        use std::sync::OnceLock;
        static KEY: OnceLock<(RsaPrivateKey, Jwk)> = OnceLock::new();
        let (private, jwk) = KEY.get_or_init(|| {
            let mut rng = rand::thread_rng();
            let private = RsaPrivateKey::new(&mut rng, 1024).expect("rsa key");
            let public = RsaPublicKey::from(&private);
            let jwk = Jwk {
                kid: Some("test-key".into()),
                kty: "RSA".into(),
                alg: Some("RS256".into()),
                r#use: Some("sig".into()),
                n: Some(b64url_encode(&public.n().to_bytes_be())),
                e: Some(b64url_encode(&public.e().to_bytes_be())),
                crv: None,
                x: None,
                y: None,
            };
            (private, jwk)
        });
        (private.clone(), jwk.clone())
    }

    fn sign_jwt_rs256(private: &RsaPrivateKey, header: &str, payload: &str) -> String {
        let header_b64 = b64url_encode(header.as_bytes());
        let payload_b64 = b64url_encode(payload.as_bytes());
        let signing_input = format!("{header_b64}.{payload_b64}");
        let digest = Sha256::digest(signing_input.as_bytes());
        let sig = private
            .sign(Pkcs1v15Sign::new::<Sha256>(), &digest)
            .expect("sign");
        format!("{signing_input}.{}", b64url_encode(&sig))
    }

    fn valid_payload(nonce: &str) -> String {
        let exp = Utc::now().timestamp() + 300;
        format!(
            r#"{{"sub":"user-1","iss":"https://idp.example/realms/ksefolio","aud":"ksefolio-server","exp":{exp},"nonce":"{nonce}","name":"Ada","email":"ada@example.com"}}"#
        )
    }

    #[test]
    fn verify_id_token_accepts_valid_rs256() {
        let (private, jwk) = test_keypair();
        let header = r#"{"alg":"RS256","kid":"test-key","typ":"JWT"}"#;
        let token = sign_jwt_rs256(&private, header, &valid_payload("n-1"));
        let claims = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://idp.example/realms/ksefolio"),
            "ksefolio-server",
            Some("n-1"),
        )
        .expect("valid token");
        assert_eq!(claims["sub"], "user-1");
        assert_eq!(claims["name"], "Ada");
    }

    #[test]
    fn verify_id_token_accepts_valid_es256() {
        let signing_key = SigningKey::random(&mut rand::thread_rng());
        let verifying_key = EcdsaVerifyingKey::from(&signing_key);
        let point = verifying_key.to_encoded_point(false);
        let jwk = Jwk {
            kid: Some("ec-ephemeral".into()),
            kty: "EC".into(),
            alg: Some("ES256".into()),
            r#use: Some("sig".into()),
            n: None,
            e: None,
            crv: Some("P-256".into()),
            x: Some(b64url_encode(point.x().expect("x"))),
            y: Some(b64url_encode(point.y().expect("y"))),
        };
        let header = r#"{"alg":"ES256","kid":"ec-ephemeral","typ":"JWT"}"#;
        let header_b64 = b64url_encode(header.as_bytes());
        let payload_b64 = b64url_encode(valid_payload("n-ec").as_bytes());
        let signing_input = format!("{header_b64}.{payload_b64}");
        let sig: EcdsaSignature = signing_key.sign(signing_input.as_bytes());
        let token = format!("{signing_input}.{}", b64url_encode(&sig.to_bytes()));
        let claims = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://idp.example/realms/ksefolio"),
            "ksefolio-server",
            Some("n-ec"),
        )
        .expect("valid ES256 token");
        assert_eq!(claims["sub"], "user-1");
    }

    #[test]
    fn verify_id_token_rejects_bad_signature() {
        let (private, jwk) = test_keypair();
        let header = r#"{"alg":"RS256","kid":"test-key","typ":"JWT"}"#;
        let mut token = sign_jwt_rs256(&private, header, &valid_payload("n-1"));
        let last = token.pop().unwrap();
        token.push(if last == 'A' { 'B' } else { 'A' });
        let err = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://idp.example/realms/ksefolio"),
            "ksefolio-server",
            Some("n-1"),
        )
        .unwrap_err();
        assert!(matches!(err, OidcError::IdToken(_)));
        assert!(err.to_string().contains("signature"));
    }

    #[test]
    fn verify_id_token_rejects_wrong_issuer() {
        let (private, jwk) = test_keypair();
        let header = r#"{"alg":"RS256","kid":"test-key","typ":"JWT"}"#;
        let token = sign_jwt_rs256(&private, header, &valid_payload("n-1"));
        let err = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://other.example/realms/ksefolio"),
            "ksefolio-server",
            Some("n-1"),
        )
        .unwrap_err();
        assert!(err.to_string().contains("iss"));
    }

    #[test]
    fn verify_id_token_accepts_issuer_alias() {
        let (private, jwk) = test_keypair();
        let header = r#"{"alg":"RS256","kid":"test-key","typ":"JWT"}"#;
        let token = sign_jwt_rs256(&private, header, &valid_payload("n-1"));
        let accepted = vec![
            "http://keycloak:8080/realms/ksefolio".into(),
            "https://idp.example/realms/ksefolio".into(),
        ];
        verify_id_token(&token, &[jwk], &accepted, "ksefolio-server", Some("n-1"))
            .expect("alias iss");
    }

    #[test]
    fn verify_id_token_rejects_wrong_audience() {
        let (private, jwk) = test_keypair();
        let header = r#"{"alg":"RS256","kid":"test-key","typ":"JWT"}"#;
        let token = sign_jwt_rs256(&private, header, &valid_payload("n-1"));
        let err = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://idp.example/realms/ksefolio"),
            "other-client",
            Some("n-1"),
        )
        .unwrap_err();
        assert!(err.to_string().contains("aud"));
    }

    #[test]
    fn verify_id_token_rejects_expired() {
        let (private, jwk) = test_keypair();
        let header = r#"{"alg":"RS256","kid":"test-key","typ":"JWT"}"#;
        let exp = Utc::now().timestamp() - 600;
        let payload = format!(
            r#"{{"sub":"user-1","iss":"https://idp.example/realms/ksefolio","aud":"ksefolio-server","exp":{exp},"nonce":"n-1"}}"#
        );
        let token = sign_jwt_rs256(&private, header, &payload);
        let err = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://idp.example/realms/ksefolio"),
            "ksefolio-server",
            Some("n-1"),
        )
        .unwrap_err();
        assert!(err.to_string().contains("expired"));
    }

    #[test]
    fn verify_id_token_rejects_nonce_mismatch() {
        let (private, jwk) = test_keypair();
        let header = r#"{"alg":"RS256","kid":"test-key","typ":"JWT"}"#;
        let token = sign_jwt_rs256(&private, header, &valid_payload("n-1"));
        let err = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://idp.example/realms/ksefolio"),
            "ksefolio-server",
            Some("n-other"),
        )
        .unwrap_err();
        assert!(err.to_string().contains("nonce"));
    }

    #[test]
    fn verify_id_token_rejects_none_alg() {
        let (_, jwk) = test_keypair();
        let header = b64url_encode(br#"{"alg":"none","typ":"JWT"}"#);
        let payload = b64url_encode(valid_payload("n-1").as_bytes());
        let token = format!("{header}.{payload}.x");
        let err = verify_id_token(
            &token,
            &[jwk],
            &issuers("https://idp.example/realms/ksefolio"),
            "ksefolio-server",
            Some("n-1"),
        )
        .unwrap_err();
        assert!(err.to_string().contains("unsupported id_token alg"));
    }

    #[tokio::test]
    async fn refreshes_jwks_once_on_kid_miss() {
        let mut rng = rand::thread_rng();
        let old_private = RsaPrivateKey::new(&mut rng, 1024).expect("old rsa");
        let old_public = RsaPublicKey::from(&old_private);
        let old_jwk = Jwk {
            kid: Some("kid-old".into()),
            kty: "RSA".into(),
            alg: Some("RS256".into()),
            r#use: Some("sig".into()),
            n: Some(b64url_encode(&old_public.n().to_bytes_be())),
            e: Some(b64url_encode(&old_public.e().to_bytes_be())),
            crv: None,
            x: None,
            y: None,
        };

        let new_private = RsaPrivateKey::new(&mut rng, 1024).expect("new rsa");
        let new_public = RsaPublicKey::from(&new_private);
        let new_jwk = Jwk {
            kid: Some("kid-new".into()),
            kty: "RSA".into(),
            alg: Some("RS256".into()),
            r#use: Some("sig".into()),
            n: Some(b64url_encode(&new_public.n().to_bytes_be())),
            e: Some(b64url_encode(&new_public.e().to_bytes_be())),
            crv: None,
            x: None,
            y: None,
        };

        let hits = Arc::new(AtomicUsize::new(0));
        let hits_h = hits.clone();
        let old_jwk_h = old_jwk.clone();
        let new_jwk_h = new_jwk.clone();
        let app = Router::new().route(
            "/jwks",
            get(move || {
                let hits = hits_h.clone();
                let old_jwk = old_jwk_h.clone();
                let new_jwk = new_jwk_h.clone();
                async move {
                    let n = hits.fetch_add(1, Ordering::SeqCst);
                    let keys = if n == 0 { vec![old_jwk] } else { vec![new_jwk] };
                    Json(JwksDocument { keys })
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            axum::serve(listener, app).await.expect("serve");
        });

        let jwks_uri = format!("http://{addr}/jwks");
        let client = OidcClient::new();
        let _ = client.jwks_keys(&jwks_uri, false).await.expect("warm");
        assert_eq!(hits.load(Ordering::SeqCst), 1);

        let header = r#"{"alg":"RS256","kid":"kid-new","typ":"JWT"}"#;
        let token = sign_jwt_rs256(&new_private, header, &valid_payload("n-rot"));
        let claims = client
            .verify_id_token_refreshing_jwks(
                &jwks_uri,
                &token,
                &issuers("https://idp.example/realms/ksefolio"),
                "ksefolio-server",
                Some("n-rot"),
            )
            .await
            .expect("refresh then verify");
        assert_eq!(claims["sub"], "user-1");
        assert_eq!(hits.load(Ordering::SeqCst), 2);
    }
}
