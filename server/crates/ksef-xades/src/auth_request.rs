//! AuthTokenRequest 2.1 XML builder (unsigned).

use thiserror::Error;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ContextIdentifier {
    Nip(String),
    InternalId(String),
    NipVatUe(String),
}

#[derive(Debug, Error)]
pub enum AuthRequestError {
    #[error("invalid challenge format")]
    InvalidChallenge,
    #[error("invalid NIP")]
    InvalidNip,
    #[error("context identifier does not match AuthTokenRequest 2.1 schema")]
    InvalidContextIdentifier,
    #[error(
        "NipVatUe is disabled: the pinned AuthTokenRequest 2.1 XSD pattern does not validate its intended value format"
    )]
    UnsupportedNipVatUe,
}

pub struct AuthRequestBuilder {
    challenge: String,
    context: ContextIdentifier,
    subject_identifier_type: &'static str,
    authorization_policy_xml: Option<String>,
}

impl AuthRequestBuilder {
    pub fn new(challenge: impl Into<String>, context: ContextIdentifier) -> Self {
        Self {
            challenge: challenge.into(),
            context,
            subject_identifier_type: "certificateSubject",
            authorization_policy_xml: None,
        }
    }

    pub fn with_certificate_fingerprint(mut self) -> Self {
        self.subject_identifier_type = "certificateFingerprint";
        self
    }

    /// AuthorizationPolicy is only emitted when explicitly configured.
    pub fn with_authorization_policy_xml(mut self, xml: impl Into<String>) -> Self {
        self.authorization_policy_xml = Some(xml.into());
        self
    }

    pub fn build(&self) -> Result<Vec<u8>, AuthRequestError> {
        validate_challenge(&self.challenge)?;
        let (ctx_element, ctx_value) = match &self.context {
            ContextIdentifier::Nip(nip) => {
                if !is_nip(nip) {
                    return Err(AuthRequestError::InvalidNip);
                }
                ("Nip", nip.as_str())
            }
            ContextIdentifier::InternalId(value) => {
                if !is_internal_id(value) {
                    return Err(AuthRequestError::InvalidContextIdentifier);
                }
                ("InternalId", value.as_str())
            }
            ContextIdentifier::NipVatUe(_) => return Err(AuthRequestError::UnsupportedNipVatUe),
        };

        let mut xml = String::new();
        xml.push_str(r#"<?xml version="1.0" encoding="UTF-8"?>"#);
        xml.push_str(r#"<AuthTokenRequest xmlns="http://ksef.mf.gov.pl/auth/token/2.1">"#);
        xml.push_str(&format!(
            "<Challenge>{}</Challenge>",
            escape(self.challenge.as_str())
        ));
        xml.push_str("<ContextIdentifier>");
        xml.push_str(&format!(
            "<{ctx_element}>{}</{ctx_element}>",
            escape(ctx_value)
        ));
        xml.push_str("</ContextIdentifier>");
        xml.push_str(&format!(
            "<SubjectIdentifierType>{}</SubjectIdentifierType>",
            escape(self.subject_identifier_type)
        ));
        if let Some(policy) = &self.authorization_policy_xml {
            xml.push_str(policy);
        }
        xml.push_str("</AuthTokenRequest>");
        Ok(xml.into_bytes())
    }
}

fn validate_challenge(challenge: &str) -> Result<(), AuthRequestError> {
    let parts: Vec<_> = challenge.split('-').collect();
    let valid = challenge.len() == 36
        && parts.len() == 5
        && parts[0].len() == 8
        && parts[0].bytes().all(|byte| byte.is_ascii_digit())
        && parts[1] == "CR"
        && parts[2].len() == 10
        && parts[2].bytes().all(is_upper_hex)
        && parts[3].len() == 10
        && parts[3].bytes().all(is_upper_hex)
        && parts[4].len() == 2
        && parts[4].bytes().all(is_upper_hex);
    if !valid {
        return Err(AuthRequestError::InvalidChallenge);
    }
    Ok(())
}

fn is_upper_hex(byte: u8) -> bool {
    byte.is_ascii_digit() || (b'A'..=b'F').contains(&byte)
}

fn is_nip(value: &str) -> bool {
    let bytes = value.as_bytes();
    bytes.len() == 10
        && bytes.iter().all(u8::is_ascii_digit)
        && bytes[0] != b'0'
        && (bytes[1] != b'0' || bytes[2] != b'0')
}

fn is_internal_id(value: &str) -> bool {
    value
        .split_once('-')
        .is_some_and(|(nip, suffix)| is_nip(nip) && is_ascii_digits(suffix, 5, 5))
}

fn is_ascii_digits(value: &str, min: usize, max: usize) -> bool {
    (min..=max).contains(&value.len()) && value.bytes().all(|byte| byte.is_ascii_digit())
}

fn escape(value: &str) -> String {
    value
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&apos;")
}
