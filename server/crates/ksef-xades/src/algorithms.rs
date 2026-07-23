//! Algorithm URIs accepted for KSeF AuthTokenRequest XAdES-BES.

pub const EXCLUSIVE_C14N: &str = "http://www.w3.org/2001/10/xml-exc-c14n#";
pub const DIGEST_SHA256: &str = "http://www.w3.org/2001/04/xmlenc#sha256";
pub const SIGNATURE_RSA_SHA256: &str = "http://www.w3.org/2001/04/xmldsig-more#rsa-sha256";
pub const TRANSFORM_ENVELOPED: &str = "http://www.w3.org/2000/09/xmldsig#enveloped-signature";
pub const TYPE_SIGNED_PROPERTIES: &str = "http://uri.etsi.org/01903#SignedProperties";
pub const FORBIDDEN_SHA1_DIGEST: &str = "http://www.w3.org/2000/09/xmldsig#sha1";
pub const FORBIDDEN_RSA_SHA1: &str = "http://www.w3.org/2000/09/xmldsig#rsa-sha1";
