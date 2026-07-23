//! Export encryption material: AES session key wrapped with RSA-OAEP SHA-256.

use rand::RngCore;
use rsa::oaep::Oaep;
use rsa::{RsaPrivateKey, RsaPublicKey};
use sha2::Sha256;
use zeroize::{Zeroize, ZeroizeOnDrop};

#[derive(Zeroize, ZeroizeOnDrop)]
pub struct ExportEncryptionMaterial {
    pub aes_key: [u8; 32],
    pub iv: [u8; 16],
}

impl ExportEncryptionMaterial {
    pub fn generate(rng: &mut (impl RngCore + rand::CryptoRng)) -> Self {
        let mut aes_key = [0u8; 32];
        let mut iv = [0u8; 16];
        rng.fill_bytes(&mut aes_key);
        rng.fill_bytes(&mut iv);
        Self { aes_key, iv }
    }
}

/// Wrap a 256-bit AES key with an RSA public key using OAEP SHA-256.
pub fn wrap_aes_key_oaep_sha256(
    public_key: &RsaPublicKey,
    aes_key: &[u8; 32],
    rng: &mut (impl RngCore + rand::CryptoRng),
) -> Result<Vec<u8>, rsa::Error> {
    public_key.encrypt(rng, Oaep::new::<Sha256>(), aes_key)
}

/// Test helper: unwrap with the matching private key.
pub fn unwrap_aes_key_oaep_sha256(
    private_key: &RsaPrivateKey,
    ciphertext: &[u8],
) -> Result<Vec<u8>, rsa::Error> {
    private_key.decrypt(Oaep::new::<Sha256>(), ciphertext)
}

#[cfg(test)]
mod tests {
    use super::*;
    use rand::rngs::OsRng;
    use zeroize::ZeroizeOnDrop;

    #[test]
    fn encryption_round_trip_with_ephemeral_key() {
        let mut rng = OsRng;
        let private = RsaPrivateKey::new(&mut rng, 2048).unwrap();
        let public = RsaPublicKey::from(&private);
        let material = ExportEncryptionMaterial::generate(&mut rng);
        let wrapped = wrap_aes_key_oaep_sha256(&public, &material.aes_key, &mut rng).unwrap();
        let wrapped2 = wrap_aes_key_oaep_sha256(&public, &material.aes_key, &mut rng).unwrap();
        assert_ne!(wrapped, wrapped2, "OAEP must be nondeterministic");
        let plain = unwrap_aes_key_oaep_sha256(&private, &wrapped).unwrap();
        assert_eq!(plain, material.aes_key);
    }

    #[test]
    fn export_material_is_zeroizable_and_zeroizes_on_drop() {
        fn assert_zeroize_on_drop<T: ZeroizeOnDrop>() {}

        assert_zeroize_on_drop::<ExportEncryptionMaterial>();
        let mut material = ExportEncryptionMaterial {
            aes_key: [0xA5; 32],
            iv: [0x5A; 16],
        };
        material.zeroize();
        assert_eq!(material.aes_key, [0; 32]);
        assert_eq!(material.iv, [0; 16]);
    }
}
