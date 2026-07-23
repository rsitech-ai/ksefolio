use ksefolio_ksef_xades::{
    verify_xades_bes, AuthRequestBuilder, ContextIdentifier, EphemeralRsaSigningProvider,
    XadesBesSigner, XadesSigner,
};

#[tokio::test]
async fn generated_signature_verifies_independently() {
    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let unsigned = AuthRequestBuilder::new(
        "20260721-CR-0000000000-0000000000-00",
        ContextIdentifier::Nip("1111111111".into()),
    )
    .build()
    .unwrap();
    let signed = XadesBesSigner
        .sign_auth_request(&unsigned, provider.key_ref(), &provider)
        .await
        .unwrap();
    let report = verify_xades_bes(&signed).expect("signature must verify");
    assert!(report.signature_value_valid);
    assert!(report.signed_properties_reference_valid);
    assert!(report.document_reference_valid);
    assert!(report.certificate_digest_valid);
    assert_eq!(report.unresolved_reference_count, 0);
}

#[tokio::test]
async fn detects_signed_properties_tampering() {
    let provider = EphemeralRsaSigningProvider::generate().unwrap();
    let unsigned = AuthRequestBuilder::new(
        "20260721-CR-0000000000-0000000000-00",
        ContextIdentifier::Nip("1111111111".into()),
    )
    .build()
    .unwrap();
    let signed = XadesBesSigner
        .sign_auth_request(&unsigned, provider.key_ref(), &provider)
        .await
        .unwrap();
    let tampered = String::from_utf8(signed)
        .unwrap()
        .replace("SigningTime", "SigningXime");
    let result = verify_xades_bes(tampered.as_bytes());
    assert!(
        result.is_err()
            || result
                .as_ref()
                .map(|r| !r.signed_properties_reference_valid || !r.signature_value_valid)
                .unwrap_or(false)
    );
}

#[test]
fn unsigned_auth_request_uses_21_namespace() {
    let xml = AuthRequestBuilder::new(
        "20260721-CR-0000000000-0000000000-00",
        ContextIdentifier::Nip("5261040828".into()),
    )
    .build()
    .unwrap();
    let text = String::from_utf8(xml).unwrap();
    assert!(text.contains("http://ksef.mf.gov.pl/auth/token/2.1"));
    assert!(text.contains("<SubjectIdentifierType>certificateSubject</SubjectIdentifierType>"));
    assert!(!text.contains("AuthorizationPolicy"));
}
