//! XAdES-BES AuthTokenRequest signer.

use crate::algorithms::{
    DIGEST_SHA256, EXCLUSIVE_C14N, SIGNATURE_RSA_SHA256, TRANSFORM_ENVELOPED,
    TYPE_SIGNED_PROPERTIES,
};
use crate::c14n::canonicalize_exclusive;
use crate::model::{DigestAlgorithm, KeyRef, SignDigestRequest};
use crate::provider::SigningProvider;
use async_trait::async_trait;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use rand::RngCore;
use sha2::{Digest, Sha256};
use thiserror::Error;

#[derive(Debug, Error)]
pub enum XadesError {
    #[error("signing: {0}")]
    Signing(#[from] crate::provider::SigningError),
    #[error("invalid unsigned xml")]
    InvalidXml,
    #[error("{0}")]
    Internal(String),
}

#[derive(Debug, Default, Clone)]
pub struct SignOptions {
    pub signature_id: Option<String>,
    pub signed_props_id: Option<String>,
    pub document_id: Option<String>,
    pub key_info_id: Option<String>,
    pub signing_time: Option<String>,
}

#[async_trait]
pub trait XadesSigner: Send + Sync {
    async fn sign_auth_request(
        &self,
        unsigned_xml: &[u8],
        key_ref: &KeyRef,
        signing_provider: &dyn SigningProvider,
    ) -> Result<Vec<u8>, XadesError>;
}

#[derive(Debug, Default)]
pub struct XadesBesSigner;

impl XadesBesSigner {
    fn random_id() -> String {
        let mut bytes = [0u8; 16];
        rand::rngs::OsRng.fill_bytes(&mut bytes);
        format!("id-{}", hex::encode(bytes))
    }

    pub async fn sign_auth_request_with_options(
        &self,
        unsigned_xml: &[u8],
        key_ref: &KeyRef,
        signing_provider: &dyn SigningProvider,
        options: &SignOptions,
    ) -> Result<Vec<u8>, XadesError> {
        let unsigned = std::str::from_utf8(unsigned_xml).map_err(|_| XadesError::InvalidXml)?;
        if unsigned.contains("<!DOCTYPE") || unsigned.contains("<!ENTITY") {
            return Err(XadesError::InvalidXml);
        }
        let chain = signing_provider.certificate_chain(key_ref).await?;
        let leaf = chain
            .der_certificates
            .first()
            .ok_or_else(|| XadesError::Internal("empty certificate chain".into()))?;
        let cert_digest = B64.encode(Sha256::digest(leaf));
        let cert_elements: String = chain
            .der_certificates
            .iter()
            .map(|der| {
                format!(
                    "<ds:X509Certificate>{}</ds:X509Certificate>",
                    B64.encode(der)
                )
            })
            .collect();

        let signature_id = options.signature_id.clone().unwrap_or_else(Self::random_id);
        let signed_props_id = options
            .signed_props_id
            .clone()
            .unwrap_or_else(Self::random_id);
        let document_id = options.document_id.clone().unwrap_or_else(Self::random_id);
        let key_info_id = options.key_info_id.clone().unwrap_or_else(Self::random_id);
        let signing_time = options
            .signing_time
            .clone()
            .unwrap_or_else(|| chrono::Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string());

        let signed_properties = format!(
            concat!(
                r##"<xades:SignedProperties xmlns:xades="http://uri.etsi.org/01903/v1.3.2#" Id="{id}">"##,
                r##"<xades:SignedSignatureProperties><xades:SigningTime>{time}</xades:SigningTime>"##,
                r##"<xades:SigningCertificate><xades:Cert><xades:CertDigest>"##,
                r##"<ds:DigestMethod xmlns:ds="http://www.w3.org/2000/09/xmldsig#" Algorithm="{digest_algo}"/>"##,
                r##"<ds:DigestValue xmlns:ds="http://www.w3.org/2000/09/xmldsig#">{digest}</ds:DigestValue>"##,
                r##"</xades:CertDigest></xades:Cert></xades:SigningCertificate>"##,
                r##"</xades:SignedSignatureProperties></xades:SignedProperties>"##,
            ),
            id = signed_props_id,
            time = signing_time,
            digest_algo = DIGEST_SHA256,
            digest = cert_digest,
        );
        let signed_props_digest = B64.encode(Sha256::digest(
            canonicalize_exclusive(&signed_properties).as_bytes(),
        ));

        let with_id = inject_root_id(unsigned, &document_id)?;
        let doc_digest = B64.encode(Sha256::digest(canonicalize_exclusive(&with_id).as_bytes()));

        let signed_info = format!(
            concat!(
                r##"<ds:SignedInfo xmlns:ds="http://www.w3.org/2000/09/xmldsig#">"##,
                r##"<ds:CanonicalizationMethod Algorithm="{c14n}"/>"##,
                r##"<ds:SignatureMethod Algorithm="{sig_algo}"/>"##,
                r##"<ds:Reference Id="r-doc" URI="#{doc_id}">"##,
                r##"<ds:Transforms><ds:Transform Algorithm="{transform}"/></ds:Transforms>"##,
                r##"<ds:DigestMethod Algorithm="{digest_algo}"/>"##,
                r##"<ds:DigestValue>{doc_digest}</ds:DigestValue></ds:Reference>"##,
                r##"<ds:Reference Id="r-props" Type="{props_type}" URI="#{props_id}">"##,
                r##"<ds:DigestMethod Algorithm="{digest_algo}"/>"##,
                r##"<ds:DigestValue>{props_digest}</ds:DigestValue></ds:Reference></ds:SignedInfo>"##,
            ),
            c14n = EXCLUSIVE_C14N,
            sig_algo = SIGNATURE_RSA_SHA256,
            doc_id = document_id,
            transform = TRANSFORM_ENVELOPED,
            digest_algo = DIGEST_SHA256,
            doc_digest = doc_digest,
            props_type = TYPE_SIGNED_PROPERTIES,
            props_id = signed_props_id,
            props_digest = signed_props_digest,
        );
        let signed_info_c14n = canonicalize_exclusive(&signed_info);
        let signed_info_digest = Sha256::digest(signed_info_c14n.as_bytes());

        let signature = signing_provider
            .sign_digest(SignDigestRequest {
                key_ref,
                digest: &signed_info_digest,
                algorithm: DigestAlgorithm::Sha256,
            })
            .await?;
        let signature_b64 = B64.encode(&signature.0);

        let signature_xml = format!(
            concat!(
                r##"<ds:Signature xmlns:ds="http://www.w3.org/2000/09/xmldsig#" Id="{sig_id}">"##,
                "{signed_info}",
                r##"<ds:SignatureValue>{sig}</ds:SignatureValue>"##,
                r##"<ds:KeyInfo Id="{key_id}"><ds:X509Data>{certs}</ds:X509Data></ds:KeyInfo>"##,
                r##"<ds:Object><xades:QualifyingProperties xmlns:xades="http://uri.etsi.org/01903/v1.3.2#" Target="#{sig_id}">"##,
                "{signed_properties}",
                r##"</xades:QualifyingProperties></ds:Object></ds:Signature>"##,
            ),
            sig_id = signature_id,
            signed_info = signed_info,
            sig = signature_b64,
            key_id = key_info_id,
            certs = cert_elements,
            signed_properties = signed_properties,
        );

        let signed_doc = insert_signature(&with_id, &signature_xml)?;
        Ok(signed_doc.into_bytes())
    }
}

#[async_trait]
impl XadesSigner for XadesBesSigner {
    async fn sign_auth_request(
        &self,
        unsigned_xml: &[u8],
        key_ref: &KeyRef,
        signing_provider: &dyn SigningProvider,
    ) -> Result<Vec<u8>, XadesError> {
        self.sign_auth_request_with_options(
            unsigned_xml,
            key_ref,
            signing_provider,
            &SignOptions::default(),
        )
        .await
    }
}

fn inject_root_id(xml: &str, id: &str) -> Result<String, XadesError> {
    let trimmed = xml.trim();
    let start = trimmed.find('<').ok_or(XadesError::InvalidXml)?;
    let after_name = trimmed[start + 1..]
        .find(|c: char| c.is_whitespace() || c == '>')
        .map(|i| start + 1 + i)
        .ok_or(XadesError::InvalidXml)?;
    let mut out = String::new();
    out.push_str(&trimmed[..after_name]);
    out.push_str(" Id=\"");
    out.push_str(id);
    out.push('"');
    out.push_str(&trimmed[after_name..]);
    Ok(out)
}

fn insert_signature(document: &str, signature: &str) -> Result<String, XadesError> {
    let close = document
        .rfind("</AuthTokenRequest>")
        .ok_or(XadesError::InvalidXml)?;
    let mut out = String::with_capacity(document.len() + signature.len());
    out.push_str(&document[..close]);
    out.push_str(signature);
    out.push_str(&document[close..]);
    Ok(out)
}
