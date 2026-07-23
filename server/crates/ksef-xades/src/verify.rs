//! Independent XAdES-BES verification for AuthTokenRequest signatures.
//!
//! Recalculates digests and RSA signature without trusting embedded values.

use crate::algorithms::{
    DIGEST_SHA256, EXCLUSIVE_C14N, FORBIDDEN_RSA_SHA1, FORBIDDEN_SHA1_DIGEST, SIGNATURE_RSA_SHA256,
    TRANSFORM_ENVELOPED, TYPE_SIGNED_PROPERTIES,
};
use crate::c14n::canonicalize_exclusive;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use rsa::pkcs8::DecodePublicKey;
use rsa::{Pkcs1v15Sign, RsaPublicKey};
use sha2::{Digest, Sha256};
use thiserror::Error;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerificationReport {
    pub signature_value_valid: bool,
    pub signed_properties_reference_valid: bool,
    pub document_reference_valid: bool,
    pub certificate_digest_valid: bool,
    pub embedded_certificate_count: usize,
    pub uses_exclusive_c14n: bool,
    pub uses_sha256_digests: bool,
    pub uses_rsa_sha256: bool,
    pub unresolved_reference_count: usize,
}

#[derive(Debug, Error)]
pub enum VerifyError {
    #[error("forbidden xml construct")]
    ForbiddenXmlConstruct,
    #[error("duplicate id: {0}")]
    DuplicateId(String),
    #[error("unsupported algorithm")]
    UnsupportedAlgorithm,
    #[error("external reference")]
    ExternalReference,
    #[error("malformed signature")]
    Malformed,
    #[error("signature verification failed")]
    BadSignature,
    #[error("{0}")]
    Internal(String),
}

pub fn verify_xades_bes(xml: &[u8]) -> Result<VerificationReport, VerifyError> {
    let text = std::str::from_utf8(xml).map_err(|_| VerifyError::Malformed)?;
    if text.contains("<!DOCTYPE") || text.contains("<!ENTITY") {
        return Err(VerifyError::ForbiddenXmlConstruct);
    }
    if text.contains(FORBIDDEN_SHA1_DIGEST) || text.contains(FORBIDDEN_RSA_SHA1) {
        return Err(VerifyError::UnsupportedAlgorithm);
    }

    let embedded_certificates = collect_x509_certificates(text)?;
    let embedded_certificate_count = embedded_certificates.len();
    let cert_der = embedded_certificates
        .first()
        .cloned()
        .ok_or(VerifyError::Malformed)?;

    let ids = collect_ids(text)?;
    let signature =
        extract_between(text, "<ds:Signature", "</ds:Signature>").ok_or(VerifyError::Malformed)?;
    let signed_info = extract_element(signature, "ds:SignedInfo").ok_or(VerifyError::Malformed)?;
    let signature_value_b64 =
        extract_text(signature, "ds:SignatureValue").ok_or(VerifyError::Malformed)?;
    let uses_exclusive_c14n = signed_info.contains(&format!("Algorithm=\"{EXCLUSIVE_C14N}\""));
    let uses_rsa_sha256 = signed_info.contains(&format!("Algorithm=\"{SIGNATURE_RSA_SHA256}\""));
    let uses_sha256_digests = !signed_info.contains(FORBIDDEN_SHA1_DIGEST)
        && signed_info.matches(DIGEST_SHA256).count() >= 2;

    let mut unresolved = 0usize;
    let mut document_reference_valid = false;
    let mut signed_properties_reference_valid = false;

    for reference in split_references(signed_info) {
        let uri = attr_value(reference, "URI").unwrap_or("");
        if uri.is_empty() {
            return Err(VerifyError::Malformed);
        }
        if uri.starts_with("http://") || uri.starts_with("https://") {
            return Err(VerifyError::ExternalReference);
        }
        let id = uri.trim_start_matches('#');
        if !ids.contains_key(id) {
            unresolved += 1;
            continue;
        }
        let digest_value =
            extract_text(reference, "ds:DigestValue").ok_or(VerifyError::Malformed)?;
        let digest_method = extract_attr_or_text_algo(reference, "ds:DigestMethod")
            .ok_or(VerifyError::Malformed)?;
        if digest_method != DIGEST_SHA256 {
            return Err(VerifyError::UnsupportedAlgorithm);
        }

        let ref_type = attr_value(reference, "Type").unwrap_or("");
        let target_xml = if ref_type == TYPE_SIGNED_PROPERTIES
            || reference.contains("SignedProperties")
            || uri.contains("SignedProperties")
            || attr_value(reference, "Type")
                .unwrap_or("")
                .contains("SignedProperties")
        {
            let props =
                extract_element(text, "xades:SignedProperties").ok_or(VerifyError::Malformed)?;
            canonicalize_exclusive(props)
        } else if reference.contains(TRANSFORM_ENVELOPED) || reference.contains("r-doc") {
            // Document without Signature element.
            let without_sig = remove_signature(text)?;
            canonicalize_exclusive(&without_sig)
        } else {
            unresolved += 1;
            continue;
        };

        let actual = B64.encode(Sha256::digest(target_xml.as_bytes()));
        let ok = actual == digest_value.trim();
        if ref_type == TYPE_SIGNED_PROPERTIES || reference.contains("r-props") {
            signed_properties_reference_valid = ok;
        } else {
            document_reference_valid = ok;
        }
    }

    // Certificate digest inside SignedProperties.
    let cert_digest_embedded = extract_text(text, "ds:DigestValue").unwrap_or_default(); // first may be cert; re-find in CertDigest
    let cert_digest_valid = if let Some(cert_digest_block) =
        extract_between(text, "<xades:CertDigest>", "</xades:CertDigest>")
    {
        let embedded = extract_text(cert_digest_block, "ds:DigestValue").unwrap_or("");
        let actual = B64.encode(Sha256::digest(&cert_der));
        embedded.trim() == actual
    } else {
        let _ = cert_digest_embedded;
        false
    };

    let signed_info_c14n = canonicalize_exclusive(signed_info);
    let signed_info_digest = Sha256::digest(signed_info_c14n.as_bytes());
    let signature_bytes = B64
        .decode(signature_value_b64.trim())
        .map_err(|e| VerifyError::Internal(e.to_string()))?;

    let public_key = RsaPublicKey::from_public_key_der(&cert_der)
        .map_err(|e| VerifyError::Internal(e.to_string()))?;
    let signature_value_valid = public_key
        .verify(
            Pkcs1v15Sign::new::<Sha256>(),
            &signed_info_digest,
            &signature_bytes,
        )
        .is_ok();

    if !signature_value_valid && !document_reference_valid && !signed_properties_reference_valid {
        return Err(VerifyError::BadSignature);
    }

    Ok(VerificationReport {
        signature_value_valid,
        signed_properties_reference_valid,
        document_reference_valid,
        certificate_digest_valid: cert_digest_valid,
        embedded_certificate_count,
        uses_exclusive_c14n,
        uses_sha256_digests,
        uses_rsa_sha256,
        unresolved_reference_count: unresolved,
    })
}

fn collect_x509_certificates(xml: &str) -> Result<Vec<Vec<u8>>, VerifyError> {
    let mut certs = Vec::new();
    let mut rest = xml;
    let open = "<ds:X509Certificate>";
    let close = "</ds:X509Certificate>";
    while let Some(start) = rest.find(open) {
        let after = &rest[start + open.len()..];
        let end = after.find(close).ok_or(VerifyError::Malformed)?;
        let b64 = after[..end].trim();
        let der = base64::engine::general_purpose::STANDARD
            .decode(b64)
            .map_err(|e| VerifyError::Internal(e.to_string()))?;
        certs.push(der);
        rest = &after[end + close.len()..];
    }
    if certs.is_empty() {
        return Err(VerifyError::Malformed);
    }
    Ok(certs)
}

fn collect_ids(xml: &str) -> Result<std::collections::HashMap<String, ()>, VerifyError> {
    let mut map = std::collections::HashMap::new();
    let mut rest = xml;
    while let Some(idx) = rest.find(" Id=\"") {
        let after = &rest[idx + 5..];
        let end = after.find('"').ok_or(VerifyError::Malformed)?;
        let id = after[..end].to_string();
        if map.insert(id.clone(), ()).is_some() {
            return Err(VerifyError::DuplicateId(id));
        }
        rest = &after[end + 1..];
    }
    Ok(map)
}

fn extract_between<'a>(hay: &'a str, start: &str, end: &str) -> Option<&'a str> {
    let s = hay.find(start)?;
    let from = s;
    let e = hay[from..].find(end)? + from + end.len();
    Some(&hay[from..e])
}

fn extract_element<'a>(hay: &'a str, name: &str) -> Option<&'a str> {
    let open = format!("<{name}");
    let close = format!("</{name}>");
    let s = hay.find(&open)?;
    let e = hay[s..].find(&close)? + s + close.len();
    Some(&hay[s..e])
}

fn extract_text<'a>(hay: &'a str, name: &str) -> Option<&'a str> {
    let open = format!("<{name}");
    let s = hay.find(&open)?;
    let gt = hay[s..].find('>')? + s + 1;
    let close = format!("</{name}>");
    let e = hay[gt..].find(&close)? + gt;
    Some(hay[gt..e].trim())
}

fn extract_attr_or_text_algo<'a>(hay: &'a str, name: &str) -> Option<&'a str> {
    let open = format!("<{name}");
    let s = hay.find(&open)?;
    let tag_end = hay[s..].find('>')? + s;
    let tag = &hay[s..=tag_end];
    attr_value(tag, "Algorithm")
}

fn attr_value<'a>(tag: &'a str, name: &str) -> Option<&'a str> {
    let pattern = format!("{name}=\"");
    let s = tag.find(&pattern)? + pattern.len();
    let e = tag[s..].find('"')? + s;
    Some(&tag[s..e])
}

fn split_references(signed_info: &str) -> Vec<&str> {
    let mut out = Vec::new();
    let mut rest = signed_info;
    while let Some(start) = rest.find("<ds:Reference") {
        let chunk = &rest[start..];
        if let Some(end) = chunk.find("</ds:Reference>") {
            out.push(&chunk[..end + "</ds:Reference>".len()]);
            rest = &chunk[end + "</ds:Reference>".len()..];
        } else {
            break;
        }
    }
    out
}

fn remove_signature(xml: &str) -> Result<String, VerifyError> {
    let start = xml.find("<ds:Signature").ok_or(VerifyError::Malformed)?;
    let end = xml[start..]
        .find("</ds:Signature>")
        .ok_or(VerifyError::Malformed)?
        + start
        + "</ds:Signature>".len();
    let mut out = String::new();
    out.push_str(&xml[..start]);
    out.push_str(&xml[end..]);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_dtd() {
        let xml = br#"<!DOCTYPE x [<!ENTITY y SYSTEM 'file:///etc/passwd'>]><AuthTokenRequest>&y;</AuthTokenRequest>"#;
        assert!(matches!(
            verify_xades_bes(xml),
            Err(VerifyError::ForbiddenXmlConstruct)
        ));
    }

    #[test]
    fn rejects_sha1() {
        let xml = br#"<AuthTokenRequest Id="a"><ds:Signature xmlns:ds="http://www.w3.org/2000/09/xmldsig#"><ds:SignedInfo><ds:SignatureMethod Algorithm="http://www.w3.org/2000/09/xmldsig#rsa-sha1"/></ds:SignedInfo></ds:Signature></AuthTokenRequest>"#;
        assert!(matches!(
            verify_xades_bes(xml),
            Err(VerifyError::UnsupportedAlgorithm)
        ));
    }
}
