use ksefolio_ksef_xades::{AuthRequestBuilder, ContextIdentifier};

const CHALLENGE: &str = "20260721-CR-0123456789-ABCDEF0123-4A";

#[test]
fn auth_token_request_21_uses_context_choice_element() {
    let xml = AuthRequestBuilder::new(CHALLENGE, ContextIdentifier::Nip("5261040828".into()))
        .build()
        .unwrap();
    let xml = String::from_utf8(xml).unwrap();

    assert!(xml.contains(r#"<AuthTokenRequest xmlns="http://ksef.mf.gov.pl/auth/token/2.1">"#));
    assert!(xml.contains("<ContextIdentifier><Nip>5261040828</Nip></ContextIdentifier>"));
    assert!(!xml.contains("<Type>"));
    assert!(!xml.contains("<Value>"));
}

#[test]
fn auth_token_request_21_serializes_internal_id_choice() {
    let xml = AuthRequestBuilder::new(
        CHALLENGE,
        ContextIdentifier::InternalId("5261040828-12345".into()),
    )
    .build()
    .unwrap();
    assert!(String::from_utf8(xml)
        .unwrap()
        .contains("<InternalId>5261040828-12345</InternalId>"));
}

#[test]
fn auth_token_request_21_fails_closed_for_ambiguous_nip_vat_ue_xsd_pattern() {
    assert!(AuthRequestBuilder::new(
        CHALLENGE,
        ContextIdentifier::NipVatUe("5261040828-DE123456789".into()),
    )
    .build()
    .is_err());
}

#[test]
fn auth_token_request_21_rejects_context_values_outside_xsd_patterns() {
    for context in [
        ContextIdentifier::Nip("0000000000".into()),
        ContextIdentifier::InternalId("5261040828-1234".into()),
        ContextIdentifier::NipVatUe("5261040828-DE123".into()),
    ] {
        assert!(
            AuthRequestBuilder::new(CHALLENGE, context).build().is_err(),
            "invalid context unexpectedly serialized"
        );
    }
}

#[test]
fn auth_token_request_21_rejects_challenge_outside_xsd_pattern() {
    let lower_hex = "20260721-CR-0123456789-abcdef0123-4A";
    assert!(
        AuthRequestBuilder::new(lower_hex, ContextIdentifier::Nip("5261040828".into()))
            .build()
            .is_err()
    );
}
