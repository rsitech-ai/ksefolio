use ksefolio_ksef_xades::{
    verify_xades_bes, EphemeralRsaSigningProvider, SignOptions, XadesBesSigner, DIGEST_SHA256,
    EXCLUSIVE_C14N, SIGNATURE_RSA_SHA256,
};
const UNSIGNED_FIXTURE: &str =
    include_str!("../../../tests/fixtures/ksef/xades/unsigned-auth-2.1.xml");
fn golden_options() -> SignOptions {
    SignOptions {
        signature_id: Some("id-golden-sig".into()),
        signed_props_id: Some("id-golden-props".into()),
        document_id: Some("id-golden-doc".into()),
        key_info_id: Some("id-golden-key".into()),
        signing_time: Some("2026-07-21T12:00:00Z".into()),
    }
}
#[tokio::test]
async fn synthetic_golden_round_trip_verifies_all_references() {
    let provider = EphemeralRsaSigningProvider::generate_with_chain_len(2).unwrap();
    let signed = XadesBesSigner
        .sign_auth_request_with_options(
            UNSIGNED_FIXTURE.as_bytes(),
            provider.key_ref(),
            &provider,
            &golden_options(),
        )
        .await
        .unwrap();
    let report = verify_xades_bes(&signed).unwrap();
    assert!(
        report.signature_value_valid
            && report.signed_properties_reference_valid
            && report.document_reference_valid
    );
    assert_eq!(report.embedded_certificate_count, 2);
    let text = String::from_utf8(signed).unwrap();
    assert!(
        text.contains(EXCLUSIVE_C14N)
            && text.contains(DIGEST_SHA256)
            && text.contains(SIGNATURE_RSA_SHA256)
    );
}
#[test]
fn unsigned_fixture_is_auth_token_request_21() {
    assert!(UNSIGNED_FIXTURE.contains("http://ksef.mf.gov.pl/auth/token/2.1"));
}
