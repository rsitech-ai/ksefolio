use ksefolio_invoice_parser::{
    parse_fa3, BuyerIdentifier, Fa3CoverageStatus, ParseError, ParseLimits, VatBucketKind,
    FA3_FIELD_COVERAGE,
};

fn basic_fixture() -> String {
    String::from_utf8(include_bytes!("../../../tests/fixtures/fa3/basic.xml").to_vec()).unwrap()
}

#[test]
fn parses_basic_fa3_without_losing_decimal_precision() {
    let xml = include_bytes!("../../../tests/fixtures/fa3/basic.xml");
    let parsed = parse_fa3(xml, ParseLimits::production()).unwrap();
    assert_eq!(parsed.invoice.number.as_str(), "FV/SYNTHETIC/0001");
    assert_eq!(
        parsed.invoice.issue_date,
        Some(chrono::NaiveDate::from_ymd_opt(2026, 7, 1).unwrap())
    );
    assert_eq!(parsed.invoice.header.form_code, "FA");
    assert_eq!(parsed.invoice.header.system_code, "FA (3)");
    assert_eq!(parsed.invoice.header.schema_version, "1-0E");
    assert_eq!(parsed.invoice.header.variant, 3);
    assert_eq!(parsed.invoice.seller_nip, "1111111111");
    assert_eq!(
        parsed.invoice.buyer_identifier,
        BuyerIdentifier::Nip("2222222222".to_string())
    );
    assert_eq!(parsed.invoice.net.amount().to_string(), "245.00");
    assert_eq!(parsed.invoice.vat.amount().to_string(), "30.00");
    assert_eq!(parsed.invoice.gross.amount().to_string(), "275.00");
    assert_eq!(parsed.invoice.vat_buckets.len(), 13);
    assert_eq!(parsed.invoice.vat_buckets[0].kind, VatBucketKind::Standard);
    assert_eq!(
        parsed.invoice.vat_buckets[0].net.amount().to_string(),
        "100.00"
    );
    assert_eq!(
        parsed.invoice.vat_buckets[0]
            .vat
            .unwrap()
            .amount()
            .to_string(),
        "23.00"
    );
    assert_eq!(parsed.invoice.vat_buckets[12].kind, VatBucketKind::Margin);
    assert!(parsed.invoice.vat_buckets[12].vat.is_none());
    assert!(parsed.invoice.corrects.is_empty());
    assert!(parsed.unsupported_structures.is_empty());
    assert_eq!(parsed.parser_version.as_str(), env!("CARGO_PKG_VERSION"));
}

#[test]
fn parses_correction_fa3_with_corrected_document_refs() {
    let xml = include_bytes!("../../../tests/fixtures/fa3/correction.xml");
    let parsed = parse_fa3(xml, ParseLimits::production()).unwrap();
    assert_eq!(parsed.invoice.number.as_str(), "FK/SYNTHETIC/0001");
    assert_eq!(parsed.invoice.rodzaj_faktury.as_deref(), Some("KOR"));
    assert_eq!(parsed.invoice.net.amount().to_string(), "-200.00");
    assert_eq!(parsed.invoice.vat.amount().to_string(), "-46.00");
    assert_eq!(parsed.invoice.gross.amount().to_string(), "-246.00");
    assert_eq!(parsed.invoice.corrects.len(), 1);
    assert_eq!(
        parsed.invoice.corrects[0].number.as_deref(),
        Some("FV/SYNTHETIC/0001")
    );
    assert_eq!(
        parsed.invoice.corrects[0].ksef_number.as_deref(),
        Some("1111111111-20260701-ABCDEF-123456-AB")
    );
}

#[test]
fn fails_closed_when_required_headers_or_identifiers_are_missing() {
    let missing_header = basic_fixture().replace(
        "  <Naglowek>\n    <KodFormularza kodSystemowy=\"FA (3)\" wersjaSchemy=\"1-0E\">FA</KodFormularza>\n    <WariantFormularza>3</WariantFormularza>\n    <DataWytworzeniaFa>2026-07-01T10:00:00Z</DataWytworzeniaFa>\n  </Naglowek>\n",
        "",
    );
    assert_eq!(
        parse_fa3(missing_header.as_bytes(), ParseLimits::production()),
        Err(ParseError::MissingField("Naglowek/KodFormularza"))
    );

    let missing_seller_nip = basic_fixture().replacen("<NIP>1111111111</NIP>", "", 1);
    assert_eq!(
        parse_fa3(missing_seller_nip.as_bytes(), ParseLimits::production()),
        Err(ParseError::MissingField("Podmiot1/DaneIdentyfikacyjne/NIP"))
    );

    let missing_buyer_identifier = basic_fixture().replacen("<NIP>2222222222</NIP>", "", 1);
    assert_eq!(
        parse_fa3(
            missing_buyer_identifier.as_bytes(),
            ParseLimits::production()
        ),
        Err(ParseError::MissingField(
            "Podmiot2/DaneIdentyfikacyjne/identifier"
        ))
    );
}

#[test]
fn rejects_invalid_required_document_values_and_namespace() {
    let invalid_date = basic_fixture().replace("<P_1>2026-07-01</P_1>", "<P_1>not-a-date</P_1>");
    assert_eq!(
        parse_fa3(invalid_date.as_bytes(), ParseLimits::production()),
        Err(ParseError::InvalidField("Fa/P_1"))
    );

    let invalid_namespace = basic_fixture().replace(
        "http://crd.gov.pl/wzor/2025/06/25/13775/",
        "urn:synthetic:not-fa3",
    );
    assert_eq!(
        parse_fa3(invalid_namespace.as_bytes(), ParseLimits::production()),
        Err(ParseError::InvalidField("Faktura/@xmlns"))
    );
}

#[test]
fn reports_present_structures_that_are_detected_but_not_parsed() {
    let xml = include_bytes!("../../../tests/fixtures/fa3/line-item.xml");
    let parsed = parse_fa3(xml, ParseLimits::production()).unwrap();
    assert_eq!(parsed.unsupported_structures, ["Fa/FaWiersz"]);
}

#[test]
fn coverage_table_keeps_unsupported_fa3_structures_explicit() {
    let unsupported: Vec<_> = FA3_FIELD_COVERAGE
        .iter()
        .filter(|entry| entry.status == Fa3CoverageStatus::DetectedNotParsed)
        .map(|entry| entry.path)
        .collect();
    assert_eq!(
        unsupported,
        [
            "Fa/DodatkowyOpis",
            "Fa/FaWiersz",
            "Fa/Rozliczenie",
            "Fa/Platnosc",
            "Fa/WarunkiTransakcji",
            "Fa/Zamowienie",
            "Zalacznik",
        ]
    );
}

#[test]
fn rejects_dtd_and_entity_declarations() {
    let xml = br#"<!DOCTYPE x [<!ENTITY y SYSTEM 'file:///etc/passwd'>]><Invoice>&y;</Invoice>"#;
    assert!(matches!(
        parse_fa3(xml, ParseLimits::production()),
        Err(ParseError::ForbiddenXmlConstruct)
    ));
}
