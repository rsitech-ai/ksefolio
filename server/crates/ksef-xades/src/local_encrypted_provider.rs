//! AES-256-GCM sealed local signing-key provider.
//!
//! The sealed file holds a certificate chain and PKCS#8 RSA private key. It is
//! intentionally a local-development escape hatch; production deployments should
//! use PKCS#11 or a managed KMS.

use crate::model::{CertificateChain, DigestAlgorithm, KeyRef, SignDigestRequest, SignatureBytes};
use crate::provider::{SigningError, SigningProvider};
use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use argon2::{Algorithm, Argon2, Params, Version};
use async_trait::async_trait;
use rand::rngs::OsRng;
use rand::{CryptoRng, RngCore};
use rsa::pkcs8::{DecodePrivateKey, EncodePrivateKey};
use rsa::{Pkcs1v15Sign, RsaPrivateKey};
use sha2::Sha256;
use std::fmt;
use std::path::{Path, PathBuf};
use zeroize::Zeroizing;

pub const ENV_KEY_PATH: &str = "KSEFOLIO_LOCAL_KEY_PATH";
pub const ENV_KEY_PASSPHRASE: &str = "KSEFOLIO_LOCAL_KEY_PASSPHRASE";
pub const ENV_KEY_PASSPHRASE_FILE: &str = "KSEFOLIO_LOCAL_KEY_PASSPHRASE_FILE";
pub const ENV_KEY_REF: &str = "KSEFOLIO_LOCAL_KEY_REF";
pub const ENV_ALLOW_SOFTWARE_KEYS: &str = "KSEFOLIO_ALLOW_SOFTWARE_KEYS";
pub const ENV_SIGNING_KEY_PATH: &str = "KSEFOLIO_LOCAL_SIGNING_KEY_PATH";
pub const ENV_SIGNING_KEY_PASSPHRASE: &str = "KSEFOLIO_LOCAL_SIGNING_KEY_PASSPHRASE";
pub const ENV_SIGNING_KEY_PASSPHRASE_FILE: &str = "KSEFOLIO_LOCAL_SIGNING_KEY_PASSPHRASE_FILE";
pub const MAGIC: &[u8] = b"KSEFOLIO_LOCAL_KEY_V2\n";

const LEGACY_MAGIC_V1: &[u8] = b"KSEFOLIO_LOCAL_KEY_V1\n";
const ARGON2_VERSION: u8 = 0x13;
const ARGON2_M_COST: u32 = 64 * 1024;
const ARGON2_T_COST: u32 = 3;
const ARGON2_P_COST: u32 = 4;
const SALT_LEN: usize = 16;
const NONCE_LEN: usize = 12;
const GCM_TAG_LEN: usize = 16;
const M_COST_OFFSET: usize = MAGIC.len() + 1;
const T_COST_OFFSET: usize = M_COST_OFFSET + 4;
const P_COST_OFFSET: usize = T_COST_OFFSET + 4;
const SALT_OFFSET: usize = P_COST_OFFSET + 4;
const NONCE_OFFSET: usize = SALT_OFFSET + SALT_LEN;
const HEADER_LEN: usize = NONCE_OFFSET + NONCE_LEN;

pub struct LocalEncryptedKeyProvider {
    key_ref: KeyRef,
    private_key: RsaPrivateKey,
    certificate_chain: CertificateChain,
    path: PathBuf,
}

impl LocalEncryptedKeyProvider {
    /// Loads a sealed local key only when software keys are expressly enabled.
    pub fn from_env() -> Result<Self, SigningError> {
        if std::env::var(ENV_ALLOW_SOFTWARE_KEYS).as_deref() != Ok("true") {
            return Err(SigningError::ExportRefused);
        }
        let path = std::env::var(ENV_SIGNING_KEY_PATH)
            .or_else(|_| std::env::var(ENV_KEY_PATH))
            .map(PathBuf::from)
            .map_err(|_| {
                SigningError::Internal(format!(
                    "{ENV_SIGNING_KEY_PATH} or {ENV_KEY_PATH} is required"
                ))
            })?;
        let passphrase = if let Ok(path) = std::env::var(ENV_SIGNING_KEY_PASSPHRASE_FILE)
            .or_else(|_| std::env::var(ENV_KEY_PASSPHRASE_FILE))
        {
            read_passphrase_file(Path::new(&path))?
        } else {
            Zeroizing::new(
                std::env::var(ENV_SIGNING_KEY_PASSPHRASE)
                    .or_else(|_| std::env::var(ENV_KEY_PASSPHRASE))
                    .map_err(|_| {
                        SigningError::Internal(format!(
                            "{ENV_SIGNING_KEY_PASSPHRASE_FILE}, {ENV_KEY_PASSPHRASE_FILE}, \
                             {ENV_SIGNING_KEY_PASSPHRASE}, or {ENV_KEY_PASSPHRASE} is required"
                        ))
                    })?,
            )
        };
        let key_ref =
            KeyRef(std::env::var(ENV_KEY_REF).unwrap_or_else(|_| "local-encrypted".into()));
        Self::load(&path, &passphrase, key_ref)
    }

    pub fn load(
        path: impl AsRef<Path>,
        passphrase: &str,
        key_ref: KeyRef,
    ) -> Result<Self, SigningError> {
        let path = path.as_ref().to_path_buf();
        let bytes = read_sealed_file(&path)?;
        let plaintext = decrypt(&bytes, passphrase)?;
        let (certificate_chain, private_key) = decode_payload(&plaintext)?;
        Ok(Self {
            key_ref,
            private_key,
            certificate_chain,
            path,
        })
    }

    /// Writes key material as an authenticated sealed file; it never returns it.
    pub fn seal(
        path: impl AsRef<Path>,
        passphrase: &str,
        certificates: &[Vec<u8>],
        private_key: &RsaPrivateKey,
    ) -> Result<(), SigningError> {
        let sealed = seal_payload(passphrase, certificates, private_key)?;
        write_sealed_file(path.as_ref(), &sealed)
    }

    /// Writes a new authenticated sealed file and refuses to overwrite any
    /// existing path.
    pub fn seal_new(
        path: impl AsRef<Path>,
        passphrase: &str,
        certificates: &[Vec<u8>],
        private_key: &RsaPrivateKey,
    ) -> Result<(), SigningError> {
        let sealed = seal_payload(passphrase, certificates, private_key)?;
        write_new_sealed_file(path.as_ref(), &sealed)
    }

    pub fn key_ref(&self) -> &KeyRef {
        &self.key_ref
    }
}

fn seal_payload(
    passphrase: &str,
    certificates: &[Vec<u8>],
    private_key: &RsaPrivateKey,
) -> Result<Vec<u8>, SigningError> {
    let private_key = private_key
        .to_pkcs8_der()
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    let payload = Zeroizing::new(encode_payload(certificates, private_key.as_bytes())?);
    encrypt(&payload, passphrase)
}

impl fmt::Debug for LocalEncryptedKeyProvider {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("LocalEncryptedKeyProvider")
            .field("key_ref", &self.key_ref)
            .field("path", &self.path)
            .field("private_key", &"<redacted>")
            .field("certificate_chain", &"<redacted>")
            .finish()
    }
}

#[async_trait]
impl SigningProvider for LocalEncryptedKeyProvider {
    async fn certificate_chain(&self, key_ref: &KeyRef) -> Result<CertificateChain, SigningError> {
        if key_ref != &self.key_ref {
            return Err(SigningError::KeyNotFound(key_ref.0.clone()));
        }
        Ok(self.certificate_chain.clone())
    }

    async fn sign_digest(
        &self,
        request: SignDigestRequest<'_>,
    ) -> Result<SignatureBytes, SigningError> {
        if request.key_ref != &self.key_ref {
            return Err(SigningError::KeyNotFound(request.key_ref.0.clone()));
        }
        if request.algorithm != DigestAlgorithm::Sha256 {
            return Err(SigningError::UnsupportedAlgorithm);
        }
        if request.digest.len() != 32 {
            return Err(SigningError::Internal(
                "SHA-256 digest must be 32 bytes".into(),
            ));
        }
        self.private_key
            .sign(Pkcs1v15Sign::new::<Sha256>(), request.digest)
            .map(SignatureBytes)
            .map_err(|e| SigningError::Internal(e.to_string()))
    }
}

fn argon2_params() -> Result<Params, SigningError> {
    Params::new(ARGON2_M_COST, ARGON2_T_COST, ARGON2_P_COST, Some(32))
        .map_err(|_| SigningError::Internal("invalid local key KDF parameters".into()))
}

fn derive_key(
    passphrase: &str,
    salt: &[u8; SALT_LEN],
) -> Result<Zeroizing<[u8; 32]>, SigningError> {
    let mut key = Zeroizing::new([0u8; 32]);
    Argon2::new(Algorithm::Argon2id, Version::V0x13, argon2_params()?)
        .hash_password_into(passphrase.as_bytes(), salt, key.as_mut())
        .map_err(|_| SigningError::Internal("could not derive local key encryption key".into()))?;
    Ok(key)
}

#[allow(deprecated)] // aes-gcm 0.10 GenericArray 0.14 shim
fn encrypt(payload: &[u8], passphrase: &str) -> Result<Vec<u8>, SigningError> {
    encrypt_with_rng(payload, passphrase, &mut OsRng)
}

#[allow(deprecated)] // aes-gcm 0.10 GenericArray 0.14 shim
fn encrypt_with_rng<R>(
    payload: &[u8],
    passphrase: &str,
    rng: &mut R,
) -> Result<Vec<u8>, SigningError>
where
    R: CryptoRng + RngCore,
{
    let mut salt = [0u8; SALT_LEN];
    let mut nonce = [0u8; NONCE_LEN];
    rng.fill_bytes(&mut salt);
    rng.fill_bytes(&mut nonce);

    let mut sealed = Vec::with_capacity(HEADER_LEN + payload.len() + GCM_TAG_LEN);
    sealed.extend_from_slice(MAGIC);
    sealed.push(ARGON2_VERSION);
    sealed.extend_from_slice(&ARGON2_M_COST.to_be_bytes());
    sealed.extend_from_slice(&ARGON2_T_COST.to_be_bytes());
    sealed.extend_from_slice(&ARGON2_P_COST.to_be_bytes());
    sealed.extend_from_slice(&salt);
    sealed.extend_from_slice(&nonce);

    let key = derive_key(passphrase, &salt)?;
    let ciphertext = Aes256Gcm::new_from_slice(key.as_ref())
        .map_err(|e| SigningError::Internal(e.to_string()))?
        .encrypt(
            Nonce::from_slice(&nonce),
            Payload {
                msg: payload,
                aad: &sealed,
            },
        )
        .map_err(|_| SigningError::Internal("could not seal key file".into()))?;
    sealed.extend_from_slice(&ciphertext);
    Ok(sealed)
}

#[allow(deprecated)] // aes-gcm 0.10 GenericArray 0.14 shim
fn decrypt(bytes: &[u8], passphrase: &str) -> Result<Zeroizing<Vec<u8>>, SigningError> {
    if bytes.starts_with(LEGACY_MAGIC_V1) {
        return Err(SigningError::Internal(
            "legacy local key file V1 is rejected; reseal the key as V2".into(),
        ));
    }
    if !bytes.starts_with(MAGIC) || bytes.len() < HEADER_LEN + GCM_TAG_LEN {
        return Err(SigningError::Internal("invalid local key file".into()));
    }

    let m_cost = read_header_u32(bytes, M_COST_OFFSET);
    let t_cost = read_header_u32(bytes, T_COST_OFFSET);
    let p_cost = read_header_u32(bytes, P_COST_OFFSET);
    if bytes[MAGIC.len()] != ARGON2_VERSION
        || m_cost != ARGON2_M_COST
        || t_cost != ARGON2_T_COST
        || p_cost != ARGON2_P_COST
    {
        return Err(SigningError::Internal(
            "unsupported local key file parameters".into(),
        ));
    }

    let salt: &[u8; SALT_LEN] = bytes[SALT_OFFSET..NONCE_OFFSET]
        .try_into()
        .map_err(|_| SigningError::Internal("invalid local key file".into()))?;
    let nonce: &[u8; NONCE_LEN] = bytes[NONCE_OFFSET..HEADER_LEN]
        .try_into()
        .map_err(|_| SigningError::Internal("invalid local key file".into()))?;
    let key = derive_key(passphrase, salt)?;
    let plaintext = Aes256Gcm::new_from_slice(key.as_ref())
        .map_err(|e| SigningError::Internal(e.to_string()))?
        .decrypt(
            Nonce::from_slice(nonce),
            Payload {
                msg: &bytes[HEADER_LEN..],
                aad: &bytes[..HEADER_LEN],
            },
        )
        .map_err(|_| SigningError::Internal("could not decrypt local key file".into()))?;
    Ok(Zeroizing::new(plaintext))
}

fn read_header_u32(bytes: &[u8], offset: usize) -> u32 {
    u32::from_be_bytes([
        bytes[offset],
        bytes[offset + 1],
        bytes[offset + 2],
        bytes[offset + 3],
    ])
}

fn encode_payload(
    certificates: &[Vec<u8>],
    private_key: &[u8],
) -> Result<Zeroizing<Vec<u8>>, SigningError> {
    let certificate_count = u32::try_from(certificates.len())
        .map_err(|_| SigningError::Internal("local key payload is too large".into()))?;
    let mut out = Zeroizing::new(Vec::new());
    out.extend_from_slice(&certificate_count.to_be_bytes());
    for cert in certificates {
        let certificate_len = u32::try_from(cert.len())
            .map_err(|_| SigningError::Internal("local key payload is too large".into()))?;
        out.extend_from_slice(&certificate_len.to_be_bytes());
        out.extend_from_slice(cert);
    }
    let private_key_len = u32::try_from(private_key.len())
        .map_err(|_| SigningError::Internal("local key payload is too large".into()))?;
    out.extend_from_slice(&private_key_len.to_be_bytes());
    out.extend_from_slice(private_key);
    Ok(out)
}

fn decode_payload(input: &[u8]) -> Result<(CertificateChain, RsaPrivateKey), SigningError> {
    if input.len() < 4 {
        return Err(SigningError::Internal("invalid local key payload".into()));
    }
    let count = read_header_u32(input, 0) as usize;
    if count == 0 || count > (input.len() - 4) / 4 {
        return Err(SigningError::Internal("invalid local key payload".into()));
    }
    let mut cursor = 4usize;
    let mut certificates = Vec::with_capacity(count);
    for _ in 0..count {
        certificates.push(read_payload_slice(input, &mut cursor)?.to_vec());
    }
    let key_bytes = read_payload_slice(input, &mut cursor)?;
    if cursor != input.len() {
        return Err(SigningError::Internal("invalid local key payload".into()));
    }
    let private_key = RsaPrivateKey::from_pkcs8_der(key_bytes)
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    Ok((
        CertificateChain {
            der_certificates: certificates,
        },
        private_key,
    ))
}

fn read_payload_slice<'a>(data: &'a [u8], cursor: &mut usize) -> Result<&'a [u8], SigningError> {
    let length_end = cursor
        .checked_add(4)
        .filter(|end| *end <= data.len())
        .ok_or_else(|| SigningError::Internal("invalid local key payload".into()))?;
    let len = read_header_u32(data, *cursor) as usize;
    *cursor = length_end;
    let value_end = cursor
        .checked_add(len)
        .filter(|end| *end <= data.len())
        .ok_or_else(|| SigningError::Internal("invalid local key payload".into()))?;
    let value = &data[*cursor..value_end];
    *cursor = value_end;
    Ok(value)
}

fn read_sealed_file(path: &Path) -> Result<Vec<u8>, SigningError> {
    use std::io::Read;

    let mut file = std::fs::File::open(path).map_err(|e| SigningError::Internal(e.to_string()))?;
    ensure_owner_only_permissions(&file)?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    Ok(bytes)
}

fn read_passphrase_file(path: &Path) -> Result<Zeroizing<String>, SigningError> {
    let file = std::fs::File::open(path).map_err(|e| SigningError::Internal(e.to_string()))?;
    ensure_owner_only_permissions(&file)?;
    let mut value =
        std::fs::read_to_string(path).map_err(|e| SigningError::Internal(e.to_string()))?;
    let trimmed_len = value.trim_end_matches(['\r', '\n']).len();
    value.truncate(trimmed_len);
    if value.is_empty() {
        return Err(SigningError::Internal(
            "local key passphrase file is empty".into(),
        ));
    }
    Ok(Zeroizing::new(value))
}

#[cfg(unix)]
fn ensure_owner_only_permissions(file: &std::fs::File) -> Result<(), SigningError> {
    use std::os::unix::fs::PermissionsExt;

    let mode = file
        .metadata()
        .map_err(|e| SigningError::Internal(e.to_string()))?
        .permissions()
        .mode()
        & 0o777;
    if mode != 0o600 {
        return Err(SigningError::Internal(
            "local key file permissions must be owner-only (0600)".into(),
        ));
    }
    Ok(())
}

#[cfg(not(unix))]
fn ensure_owner_only_permissions(_file: &std::fs::File) -> Result<(), SigningError> {
    Ok(())
}

#[cfg(unix)]
fn write_sealed_file(path: &Path, sealed: &[u8]) -> Result<(), SigningError> {
    use std::io::Write;
    use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};

    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .mode(0o600)
        .open(path)
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    file.set_permissions(std::fs::Permissions::from_mode(0o600))
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    file.set_len(0)
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    file.write_all(sealed)
        .and_then(|()| file.sync_all())
        .map_err(|e| SigningError::Internal(e.to_string()))
}

#[cfg(unix)]
fn write_new_sealed_file(path: &Path, sealed: &[u8]) -> Result<(), SigningError> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;

    let mut file = std::fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .open(path)
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    file.write_all(sealed)
        .and_then(|()| file.sync_all())
        .map_err(|e| SigningError::Internal(e.to_string()))
}

#[cfg(not(unix))]
fn write_sealed_file(path: &Path, sealed: &[u8]) -> Result<(), SigningError> {
    std::fs::write(path, sealed).map_err(|e| SigningError::Internal(e.to_string()))
}

#[cfg(not(unix))]
fn write_new_sealed_file(path: &Path, sealed: &[u8]) -> Result<(), SigningError> {
    use std::io::Write;

    let mut file = std::fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(path)
        .map_err(|e| SigningError::Internal(e.to_string()))?;
    file.write_all(sealed)
        .and_then(|()| file.sync_all())
        .map_err(|e| SigningError::Internal(e.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use rand::rngs::{OsRng, StdRng};
    use rand::SeedableRng;
    use std::sync::OnceLock;

    fn private_key() -> RsaPrivateKey {
        static KEY: OnceLock<RsaPrivateKey> = OnceLock::new();
        KEY.get_or_init(|| RsaPrivateKey::new(&mut OsRng, 2048).unwrap())
            .clone()
    }

    fn certificate() -> Vec<u8> {
        static CERTIFICATE: OnceLock<Vec<u8>> = OnceLock::new();
        CERTIFICATE
            .get_or_init(|| {
                rcgen::generate_simple_self_signed(vec!["localhost".into()])
                    .unwrap()
                    .cert
                    .der()
                    .to_vec()
            })
            .clone()
    }

    fn seal_fixture(path: &Path) {
        LocalEncryptedKeyProvider::seal(path, "test-passphrase", &[certificate()], &private_key())
            .unwrap();
    }

    #[test]
    fn v2_format_is_deterministic_with_injected_rng_and_records_parameters() {
        let mut first_rng = StdRng::seed_from_u64(7);
        let mut repeated_rng = StdRng::seed_from_u64(7);
        let mut different_rng = StdRng::seed_from_u64(8);

        let first =
            encrypt_with_rng(b"private payload", "test-passphrase", &mut first_rng).unwrap();
        let repeated =
            encrypt_with_rng(b"private payload", "test-passphrase", &mut repeated_rng).unwrap();
        let different =
            encrypt_with_rng(b"private payload", "test-passphrase", &mut different_rng).unwrap();

        assert_eq!(first, repeated);
        assert_ne!(first, different);
        assert!(first.starts_with(MAGIC));
        assert_eq!(first[MAGIC.len()], ARGON2_VERSION);
        assert_eq!(
            u32::from_be_bytes(first[M_COST_OFFSET..M_COST_OFFSET + 4].try_into().unwrap()),
            ARGON2_M_COST
        );
        assert_eq!(
            u32::from_be_bytes(first[T_COST_OFFSET..T_COST_OFFSET + 4].try_into().unwrap()),
            ARGON2_T_COST
        );
        assert_eq!(
            u32::from_be_bytes(first[P_COST_OFFSET..P_COST_OFFSET + 4].try_into().unwrap()),
            ARGON2_P_COST
        );
        assert_eq!(
            decrypt(&first, "test-passphrase").unwrap().as_slice(),
            b"private payload"
        );
    }

    #[test]
    fn seals_and_loads_v2_without_p12() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("signing-key.sealed");
        seal_fixture(&path);

        let provider =
            LocalEncryptedKeyProvider::load(&path, "test-passphrase", KeyRef("test".into()))
                .unwrap();
        assert_eq!(provider.certificate_chain.der_certificates.len(), 1);
        assert!(format!("{provider:?}").contains("<redacted>"));
        assert!(std::fs::read(path).unwrap().starts_with(MAGIC));
    }

    #[test]
    fn seal_new_refuses_to_overwrite_existing_file() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("signing-key.sealed");
        std::fs::write(&path, b"keep-me").unwrap();

        let error = LocalEncryptedKeyProvider::seal_new(
            &path,
            "test-passphrase",
            &[certificate()],
            &private_key(),
        )
        .unwrap_err();

        assert!(!error.to_string().is_empty());
        assert_eq!(std::fs::read(path).unwrap(), b"keep-me");
    }

    #[cfg(unix)]
    #[test]
    fn seal_enforces_owner_only_permissions_on_existing_file() {
        use std::os::unix::fs::PermissionsExt;

        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("signing-key.sealed");
        std::fs::write(&path, b"old contents").unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).unwrap();

        seal_fixture(&path);

        let mode = std::fs::metadata(path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
    }

    #[cfg(unix)]
    #[test]
    fn load_rejects_group_or_other_accessible_file() {
        use std::os::unix::fs::PermissionsExt;

        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("signing-key.sealed");
        seal_fixture(&path);
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o640)).unwrap();

        let error =
            LocalEncryptedKeyProvider::load(&path, "test-passphrase", KeyRef("test".into()))
                .unwrap_err();

        assert_eq!(
            error.to_string(),
            "local key file permissions must be owner-only (0600)"
        );
    }

    #[test]
    fn wrong_passphrase_is_rejected_without_details() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("signing-key.sealed");
        seal_fixture(&path);

        let error =
            LocalEncryptedKeyProvider::load(&path, "not-the-passphrase", KeyRef("test".into()))
                .unwrap_err();

        assert_eq!(error.to_string(), "could not decrypt local key file");
    }

    #[cfg(unix)]
    #[test]
    fn passphrase_file_requires_owner_only_permissions_and_trims_line_ending() {
        use std::os::unix::fs::PermissionsExt;

        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("passphrase");
        std::fs::write(&path, "test-passphrase\r\n").unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();

        assert_eq!(
            read_passphrase_file(&path).unwrap().as_str(),
            "test-passphrase"
        );

        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o640)).unwrap();
        assert_eq!(
            read_passphrase_file(&path).unwrap_err().to_string(),
            "local key file permissions must be owner-only (0600)"
        );
    }

    #[test]
    fn authenticated_v2_header_and_ciphertext_reject_tampering() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("signing-key.sealed");
        seal_fixture(&path);
        let original = std::fs::read(&path).unwrap();

        for offset in [M_COST_OFFSET, SALT_OFFSET, NONCE_OFFSET, original.len() - 1] {
            let mut tampered = original.clone();
            tampered[offset] ^= 1;
            std::fs::write(&path, tampered).unwrap();

            let error =
                LocalEncryptedKeyProvider::load(&path, "test-passphrase", KeyRef("test".into()))
                    .unwrap_err();
            assert!(
                matches!(
                    error.to_string().as_str(),
                    "unsupported local key file parameters" | "could not decrypt local key file"
                ),
                "unexpected error at offset {offset}: {error}"
            );
        }
    }

    #[test]
    fn legacy_v1_files_are_rejected_without_migration() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("legacy-signing-key.sealed");
        let mut legacy = LEGACY_MAGIC_V1.to_vec();
        legacy.extend_from_slice(&[0u8; 12 + 16]);
        write_sealed_file(&path, &legacy).unwrap();

        let error =
            LocalEncryptedKeyProvider::load(&path, "test-passphrase", KeyRef("test".into()))
                .unwrap_err();

        assert_eq!(
            error.to_string(),
            "legacy local key file V1 is rejected; reseal the key as V2"
        );
    }
}
