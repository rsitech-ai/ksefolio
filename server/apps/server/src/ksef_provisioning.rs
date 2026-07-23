use anyhow::{bail, Context};
use chrono::{DateTime, Utc};
use rsa::{
    pkcs1::DecodeRsaPublicKey, pkcs8::DecodePrivateKey, traits::PublicKeyParts, RsaPrivateKey,
    RsaPublicKey,
};
use sha2::{Digest, Sha256};
use x509_cert::{
    der::{Decode, DecodePem, Encode},
    ext::pkix::KeyUsage,
    Certificate,
};

pub struct PreparedKsefCredential {
    pub certificate_der: Vec<u8>,
    pub private_key: RsaPrivateKey,
    pub certificate_serial: String,
    pub certificate_fingerprint: String,
    pub subject: String,
    pub valid_from: DateTime<Utc>,
    pub valid_until: DateTime<Utc>,
}

pub fn prepare_ksef_credential(
    certificate_input: &[u8],
    private_key_input: &[u8],
) -> anyhow::Result<PreparedKsefCredential> {
    let (certificate_der, certificate) = decode_certificate(certificate_input)?;
    ensure_authentication_usage(&certificate)?;

    let private_key = decode_private_key(private_key_input)?;
    let certificate_public_key = certificate_rsa_public_key(&certificate)?;
    if certificate_public_key.n().bits() != 2048 || private_key.n().bits() != 2048 {
        bail!("KSeF RSA authentication keys must be exactly 2048 bits");
    }
    if certificate_public_key != RsaPublicKey::from(&private_key) {
        bail!("certificate and private key do not match");
    }

    let validity = &certificate.tbs_certificate.validity;
    let valid_from = datetime_from_unix_duration(validity.not_before.to_unix_duration())?;
    let valid_until = datetime_from_unix_duration(validity.not_after.to_unix_duration())?;
    let now = Utc::now();
    if valid_from > now {
        bail!("certificate is not valid yet");
    }
    if valid_until <= now {
        bail!("certificate is already expired");
    }
    let subject = certificate.tbs_certificate.subject.to_string();
    if subject.trim().is_empty() {
        bail!("certificate subject is empty");
    }

    Ok(PreparedKsefCredential {
        certificate_fingerprint: hex::encode(Sha256::digest(&certificate_der)),
        certificate_serial: hex::encode_upper(certificate.tbs_certificate.serial_number.as_bytes()),
        subject,
        valid_from,
        valid_until,
        certificate_der,
        private_key,
    })
}

fn decode_certificate(input: &[u8]) -> anyhow::Result<(Vec<u8>, Certificate)> {
    if let Ok(certificate) = Certificate::from_der(input) {
        return Ok((input.to_vec(), certificate));
    }

    let pem = std::str::from_utf8(input).context("certificate is neither DER nor UTF-8 PEM")?;
    let certificate = Certificate::from_pem(pem).context("certificate is not valid X.509 PEM")?;
    let der = certificate
        .to_der()
        .context("certificate could not be encoded as DER")?;
    Ok((der, certificate))
}

fn decode_private_key(input: &[u8]) -> anyhow::Result<RsaPrivateKey> {
    if let Ok(key) = RsaPrivateKey::from_pkcs8_der(input) {
        return Ok(key);
    }
    let pem = std::str::from_utf8(input)
        .context("private key is neither unencrypted PKCS#8 DER nor UTF-8 PEM")?;
    RsaPrivateKey::from_pkcs8_pem(pem).context("private key is not an unencrypted RSA PKCS#8 key")
}

fn certificate_rsa_public_key(certificate: &Certificate) -> anyhow::Result<RsaPublicKey> {
    let spki = &certificate.tbs_certificate.subject_public_key_info;
    if spki.algorithm.oid.to_string() != "1.2.840.113549.1.1.1" {
        bail!("the current KSeFolio signing provider supports RSA certificates only");
    }
    let pkcs1_der = spki
        .subject_public_key
        .as_bytes()
        .context("certificate RSA public key is not byte-aligned")?;
    RsaPublicKey::from_pkcs1_der(pkcs1_der).context("certificate RSA public key is invalid")
}

fn ensure_authentication_usage(certificate: &Certificate) -> anyhow::Result<()> {
    let Some((_, usage)) = certificate
        .tbs_certificate
        .get::<KeyUsage>()
        .context("certificate KeyUsage extension is invalid")?
    else {
        bail!(
            "certificate is not an Authentication certificate: Digital Signature KeyUsage is required"
        );
    };
    if !usage.digital_signature() {
        bail!(
            "certificate is not an Authentication certificate: Digital Signature KeyUsage is required"
        );
    }
    Ok(())
}

fn datetime_from_unix_duration(duration: std::time::Duration) -> anyhow::Result<DateTime<Utc>> {
    let seconds = i64::try_from(duration.as_secs()).context("certificate date is out of range")?;
    DateTime::from_timestamp(seconds, 0).context("certificate date is out of range")
}

#[cfg(test)]
mod tests {
    use super::*;
    use rsa::pkcs8::{EncodePrivateKey, LineEnding};

    fn certificate_and_key(usage: Option<rcgen::KeyUsagePurpose>) -> (Vec<u8>, Vec<u8>) {
        let private_key = RsaPrivateKey::new(&mut rand::rngs::OsRng, 2048).unwrap();
        let private_key_pem = private_key.to_pkcs8_pem(LineEnding::LF).unwrap();
        let key_pair = rcgen::KeyPair::from_pkcs8_pem_and_sign_algo(
            private_key_pem.as_str(),
            &rcgen::PKCS_RSA_SHA256,
        )
        .unwrap();
        let mut params = rcgen::CertificateParams::new(vec!["ksefolio.test".into()]).unwrap();
        params
            .distinguished_name
            .push(rcgen::DnType::CommonName, "ksefolio.test");
        params.key_usages = usage.into_iter().collect();
        let certificate = params.self_signed(&key_pair).unwrap();
        (
            certificate.pem().into_bytes(),
            private_key_pem.as_bytes().to_vec(),
        )
    }

    #[test]
    fn accepts_matching_rsa_authentication_certificate_and_key() {
        let (certificate, private_key) =
            certificate_and_key(Some(rcgen::KeyUsagePurpose::DigitalSignature));

        let prepared = prepare_ksef_credential(&certificate, &private_key).expect("valid input");

        assert_eq!(prepared.private_key.n().bits(), 2048);
        assert_eq!(prepared.certificate_fingerprint.len(), 64);
        assert!(prepared.valid_until > prepared.valid_from);
        assert!(prepared.subject.contains("CN=ksefolio.test"));
    }

    #[test]
    fn rejects_offline_only_certificate_usage() {
        let (certificate, private_key) =
            certificate_and_key(Some(rcgen::KeyUsagePurpose::ContentCommitment));

        let error = prepare_ksef_credential(&certificate, &private_key)
            .err()
            .expect("offline certificate must be rejected");

        assert!(error.to_string().contains("Authentication certificate"));
    }

    #[test]
    fn rejects_certificate_without_authentication_key_usage() {
        let (certificate, private_key) = certificate_and_key(None);

        let error = prepare_ksef_credential(&certificate, &private_key)
            .err()
            .expect("certificate without KeyUsage must be rejected");

        assert!(error.to_string().contains("Authentication certificate"));
    }

    #[test]
    fn rejects_not_yet_valid_certificate() {
        let private_key = RsaPrivateKey::new(&mut rand::rngs::OsRng, 2048).unwrap();
        let private_key_pem = private_key.to_pkcs8_pem(LineEnding::LF).unwrap();
        let key_pair = rcgen::KeyPair::from_pkcs8_pem_and_sign_algo(
            private_key_pem.as_str(),
            &rcgen::PKCS_RSA_SHA256,
        )
        .unwrap();
        let mut params = rcgen::CertificateParams::new(vec!["ksefolio.test".into()]).unwrap();
        params.key_usages = vec![rcgen::KeyUsagePurpose::DigitalSignature];
        params.not_before = rcgen::date_time_ymd(2099, 1, 1);
        params.not_after = rcgen::date_time_ymd(2100, 1, 1);
        let certificate = params.self_signed(&key_pair).unwrap();

        let error =
            prepare_ksef_credential(certificate.pem().as_bytes(), private_key_pem.as_bytes())
                .err()
                .expect("not-yet-valid certificate must be rejected");

        assert!(error.to_string().contains("not valid yet"));
    }

    #[test]
    fn rejects_mismatched_private_key() {
        let (certificate, _) = certificate_and_key(Some(rcgen::KeyUsagePurpose::DigitalSignature));
        let (_, other_key) = certificate_and_key(Some(rcgen::KeyUsagePurpose::DigitalSignature));

        let error = prepare_ksef_credential(&certificate, &other_key)
            .err()
            .expect("mismatched key must be rejected");

        assert!(error.to_string().contains("do not match"));
    }
}
