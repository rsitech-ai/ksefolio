//! Streaming parse of the explicitly supported FA(3) invoice subset.
//!
//! The coverage table below is part of the public contract. Major structures
//! that are not canonicalized are detected and returned in the parse outcome.

use crate::error::ParseError;
use crate::limits::ParseLimits;
use ksefolio_domain::{CurrencyCode, Money};
use quick_xml::escape::unescape;
use quick_xml::events::{BytesStart, Event};
use quick_xml::name::ResolveResult;
use quick_xml::reader::NsReader;
use rust_decimal::Decimal;
use std::collections::BTreeMap;

const FA3_NAMESPACE: &[u8] = b"http://crd.gov.pl/wzor/2025/06/25/13775/";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fa3CoverageStatus {
    Parsed,
    DetectedNotParsed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Fa3CoverageEntry {
    pub path: &'static str,
    pub status: Fa3CoverageStatus,
}

/// Auditable boundary of the canonical FA(3) view.
pub const FA3_FIELD_COVERAGE: &[Fa3CoverageEntry] = &[
    Fa3CoverageEntry {
        path: "Naglowek/*",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Podmiot1/DaneIdentyfikacyjne/{NIP,Nazwa}",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Podmiot2/DaneIdentyfikacyjne/{NIP,KodUE+NrVatUE,KodKraju+NrID,BrakID,Nazwa}",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Fa/{KodWaluty,P_1,P_2}",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Fa/P_13_1..P_13_11",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Fa/P_14_1..P_14_5",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Fa/P_14_1W..P_14_4W",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Fa/P_15",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Fa/{RodzajFaktury,DaneFaKorygowanej}",
        status: Fa3CoverageStatus::Parsed,
    },
    Fa3CoverageEntry {
        path: "Fa/DodatkowyOpis",
        status: Fa3CoverageStatus::DetectedNotParsed,
    },
    Fa3CoverageEntry {
        path: "Fa/FaWiersz",
        status: Fa3CoverageStatus::DetectedNotParsed,
    },
    Fa3CoverageEntry {
        path: "Fa/Rozliczenie",
        status: Fa3CoverageStatus::DetectedNotParsed,
    },
    Fa3CoverageEntry {
        path: "Fa/Platnosc",
        status: Fa3CoverageStatus::DetectedNotParsed,
    },
    Fa3CoverageEntry {
        path: "Fa/WarunkiTransakcji",
        status: Fa3CoverageStatus::DetectedNotParsed,
    },
    Fa3CoverageEntry {
        path: "Fa/Zamowienie",
        status: Fa3CoverageStatus::DetectedNotParsed,
    },
    Fa3CoverageEntry {
        path: "Zalacznik",
        status: Fa3CoverageStatus::DetectedNotParsed,
    },
];

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Fa3Header {
    pub form_code: String,
    pub system_code: String,
    pub schema_version: String,
    pub variant: u8,
    pub created_at: chrono::DateTime<chrono::FixedOffset>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BuyerIdentifier {
    Nip(String),
    VatEu {
        country_code: String,
        number: String,
    },
    Other {
        country_code: Option<String>,
        number: String,
    },
    NotProvided,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VatBucketKind {
    Standard,
    ReducedFirst,
    ReducedSecond,
    TaxiFlatRate,
    SpecialProcedure,
    ZeroDomestic,
    ZeroIntraCommunity,
    ZeroExport,
    Exempt,
    OutsideTerritory,
    EuServices,
    ReverseCharge,
    Margin,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VatBucket {
    pub kind: VatBucketKind,
    pub net: Money,
    /// VAT in the invoice currency. FA(3) does not define this for every bucket.
    pub vat: Option<Money>,
    /// VAT converted to PLN from the corresponding `P_14_*W` field.
    pub vat_pln: Option<Money>,
}

/// Reference to an invoice being corrected (FA(3) `DaneFaKorygowanej`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CorrectedInvoiceRef {
    pub number: Option<String>,
    pub ksef_number: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CanonicalInvoiceView {
    pub header: Fa3Header,
    pub number: String,
    pub issue_date: Option<chrono::NaiveDate>,
    pub currency: CurrencyCode,
    pub net: Money,
    pub vat: Money,
    pub gross: Money,
    pub seller_nip: String,
    pub buyer_identifier: BuyerIdentifier,
    pub seller_name: Option<String>,
    pub buyer_name: Option<String>,
    /// FA(3) `RodzajFaktury` (e.g. `VAT`, `KOR`).
    pub rodzaj_faktury: Option<String>,
    pub vat_buckets: Vec<VatBucket>,
    /// Documents this invoice corrects (`DaneFaKorygowanej` entries).
    pub corrects: Vec<CorrectedInvoiceRef>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvoiceParseOutcome {
    pub invoice: CanonicalInvoiceView,
    pub parser_version: String,
    /// Present FA(3) structures which are detected but not canonicalized.
    pub unsupported_structures: Vec<&'static str>,
}

#[derive(Debug, Clone, Copy)]
struct VatBucketSpec {
    kind: VatBucketKind,
    net_field: &'static str,
    vat_field: Option<&'static str>,
    vat_pln_field: Option<&'static str>,
}

const VAT_BUCKET_SPECS: &[VatBucketSpec] = &[
    VatBucketSpec {
        kind: VatBucketKind::Standard,
        net_field: "P_13_1",
        vat_field: Some("P_14_1"),
        vat_pln_field: Some("P_14_1W"),
    },
    VatBucketSpec {
        kind: VatBucketKind::ReducedFirst,
        net_field: "P_13_2",
        vat_field: Some("P_14_2"),
        vat_pln_field: Some("P_14_2W"),
    },
    VatBucketSpec {
        kind: VatBucketKind::ReducedSecond,
        net_field: "P_13_3",
        vat_field: Some("P_14_3"),
        vat_pln_field: Some("P_14_3W"),
    },
    VatBucketSpec {
        kind: VatBucketKind::TaxiFlatRate,
        net_field: "P_13_4",
        vat_field: Some("P_14_4"),
        vat_pln_field: Some("P_14_4W"),
    },
    VatBucketSpec {
        kind: VatBucketKind::SpecialProcedure,
        net_field: "P_13_5",
        vat_field: Some("P_14_5"),
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::ZeroDomestic,
        net_field: "P_13_6_1",
        vat_field: None,
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::ZeroIntraCommunity,
        net_field: "P_13_6_2",
        vat_field: None,
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::ZeroExport,
        net_field: "P_13_6_3",
        vat_field: None,
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::Exempt,
        net_field: "P_13_7",
        vat_field: None,
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::OutsideTerritory,
        net_field: "P_13_8",
        vat_field: None,
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::EuServices,
        net_field: "P_13_9",
        vat_field: None,
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::ReverseCharge,
        net_field: "P_13_10",
        vat_field: None,
        vat_pln_field: None,
    },
    VatBucketSpec {
        kind: VatBucketKind::Margin,
        net_field: "P_13_11",
        vat_field: None,
        vat_pln_field: None,
    },
];

struct CaptureTargets<'a> {
    form_code: &'a mut Option<String>,
    variant_raw: &'a mut Option<String>,
    created_at_raw: &'a mut Option<String>,
    number: &'a mut Option<String>,
    issue_date_raw: &'a mut Option<String>,
    currency_raw: &'a mut Option<String>,
    amount_fields: &'a mut BTreeMap<&'static str, String>,
    p15: &'a mut Option<String>,
    seller_nip: &'a mut Option<String>,
    buyer_nip: &'a mut Option<String>,
    buyer_eu_country: &'a mut Option<String>,
    buyer_eu_number: &'a mut Option<String>,
    buyer_other_country: &'a mut Option<String>,
    buyer_other_number: &'a mut Option<String>,
    buyer_no_id: &'a mut Option<String>,
    seller_name: &'a mut Option<String>,
    buyer_name: &'a mut Option<String>,
    rodzaj_faktury: &'a mut Option<String>,
    pending_corrected_number: &'a mut Option<String>,
    pending_has_ksef: &'a mut Option<String>,
    pending_corrected_ksef: &'a mut Option<String>,
    pending_no_ksef: &'a mut Option<String>,
}

pub fn parse_fa3(xml: &[u8], limits: ParseLimits) -> Result<InvoiceParseOutcome, ParseError> {
    if xml.len() > limits.max_bytes {
        return Err(ParseError::LimitsExceeded);
    }
    let text = std::str::from_utf8(xml).map_err(|_| ParseError::Malformed)?;
    if text.contains("<!DOCTYPE") || text.contains("<!ENTITY") {
        return Err(ParseError::ForbiddenXmlConstruct);
    }

    let mut reader = NsReader::from_reader(xml);
    reader.config_mut().trim_text(false);

    let mut depth = 0usize;
    let mut path: Vec<String> = Vec::new();
    let mut root_seen = false;
    let mut form_code: Option<String> = None;
    let mut system_code: Option<String> = None;
    let mut schema_version: Option<String> = None;
    let mut variant_raw: Option<String> = None;
    let mut created_at_raw: Option<String> = None;
    let mut number: Option<String> = None;
    let mut issue_date_raw: Option<String> = None;
    let mut currency_raw: Option<String> = None;
    let mut amount_fields: BTreeMap<&'static str, String> = BTreeMap::new();
    let mut p15: Option<String> = None;
    let mut seller_nip: Option<String> = None;
    let mut buyer_nip: Option<String> = None;
    let mut buyer_eu_country: Option<String> = None;
    let mut buyer_eu_number: Option<String> = None;
    let mut buyer_other_country: Option<String> = None;
    let mut buyer_other_number: Option<String> = None;
    let mut buyer_no_id: Option<String> = None;
    let mut seller_name: Option<String> = None;
    let mut buyer_name: Option<String> = None;
    let mut rodzaj_faktury: Option<String> = None;
    let mut corrects: Vec<CorrectedInvoiceRef> = Vec::new();
    let mut pending_corrected_number: Option<String> = None;
    let mut pending_has_ksef: Option<String> = None;
    let mut pending_corrected_ksef: Option<String> = None;
    let mut pending_no_ksef: Option<String> = None;
    let mut unsupported_structures: Vec<&'static str> = Vec::new();
    let mut buf = Vec::new();

    loop {
        let (resolution, event) = reader
            .read_resolved_event_into(&mut buf)
            .map_err(|_| ParseError::Malformed)?;
        match event {
            Event::Start(e) => {
                require_fa3_namespace(&resolution, root_seen)?;
                if depth == 0 && root_seen {
                    return Err(ParseError::Malformed);
                }
                depth += 1;
                if depth > limits.max_depth {
                    return Err(ParseError::LimitsExceeded);
                }
                let name = local_name(&e);
                if !root_seen {
                    if name != "Faktura" {
                        return Err(ParseError::InvalidField("Faktura"));
                    }
                    root_seen = true;
                }
                path.push(name);

                if path_is(&path, &["Faktura", "Naglowek", "KodFormularza"]) {
                    read_header_attributes(&e, &mut system_code, &mut schema_version)?;
                }
                if path_is(&path, &["Faktura", "Fa", "DaneFaKorygowanej"]) {
                    pending_corrected_number = None;
                    pending_has_ksef = None;
                    pending_corrected_ksef = None;
                    pending_no_ksef = None;
                }
                if let Some(unsupported) = unsupported_path(&path) {
                    if !unsupported_structures.contains(&unsupported) {
                        unsupported_structures.push(unsupported);
                    }
                }
            }
            Event::Empty(e) => {
                require_fa3_namespace(&resolution, root_seen)?;
                let mut empty_path = path.clone();
                empty_path.push(local_name(&e));
                if let Some(unsupported) = unsupported_path(&empty_path) {
                    if !unsupported_structures.contains(&unsupported) {
                        unsupported_structures.push(unsupported);
                    }
                }
            }
            Event::End(e) => {
                require_fa3_namespace(&resolution, root_seen)?;
                let name = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if name == "DaneFaKorygowanej"
                    && path_is(&path, &["Faktura", "Fa", "DaneFaKorygowanej"])
                {
                    let corrected_number = required_non_empty(
                        pending_corrected_number.take(),
                        "Fa/DaneFaKorygowanej/NrFaKorygowanej",
                    )?;
                    let ksef_number = match (
                        pending_has_ksef.take(),
                        pending_corrected_ksef.take(),
                        pending_no_ksef.take(),
                    ) {
                        (Some(marker), Some(value), None) if marker == "1" => Some(non_empty(
                            value,
                            "Fa/DaneFaKorygowanej/NrKSeFFaKorygowanej",
                        )?),
                        (None, None, Some(marker)) if marker == "1" => None,
                        (None, None, None) => {
                            return Err(ParseError::MissingField("Fa/DaneFaKorygowanej/NrKSeF"));
                        }
                        _ => {
                            return Err(ParseError::InvalidField("Fa/DaneFaKorygowanej/NrKSeF"));
                        }
                    };
                    corrects.push(CorrectedInvoiceRef {
                        number: Some(corrected_number),
                        ksef_number,
                    });
                }
                if path.last().map(String::as_str) != Some(name.as_str()) {
                    return Err(ParseError::Malformed);
                }
                path.pop();
                depth = depth.saturating_sub(1);
            }
            Event::Text(t) => {
                let decoded = t.decode().map_err(|_| ParseError::Malformed)?;
                let value = unescape(&decoded)
                    .map_err(|_| ParseError::Malformed)?
                    .trim()
                    .to_string();
                if value.len() > limits.max_text_node {
                    return Err(ParseError::LimitsExceeded);
                }
                if value.is_empty() {
                    buf.clear();
                    continue;
                }
                capture_text(
                    &path,
                    value,
                    CaptureTargets {
                        form_code: &mut form_code,
                        variant_raw: &mut variant_raw,
                        created_at_raw: &mut created_at_raw,
                        number: &mut number,
                        issue_date_raw: &mut issue_date_raw,
                        currency_raw: &mut currency_raw,
                        amount_fields: &mut amount_fields,
                        p15: &mut p15,
                        seller_nip: &mut seller_nip,
                        buyer_nip: &mut buyer_nip,
                        buyer_eu_country: &mut buyer_eu_country,
                        buyer_eu_number: &mut buyer_eu_number,
                        buyer_other_country: &mut buyer_other_country,
                        buyer_other_number: &mut buyer_other_number,
                        buyer_no_id: &mut buyer_no_id,
                        seller_name: &mut seller_name,
                        buyer_name: &mut buyer_name,
                        rodzaj_faktury: &mut rodzaj_faktury,
                        pending_corrected_number: &mut pending_corrected_number,
                        pending_has_ksef: &mut pending_has_ksef,
                        pending_corrected_ksef: &mut pending_corrected_ksef,
                        pending_no_ksef: &mut pending_no_ksef,
                    },
                )?;
            }
            Event::Eof => break,
            Event::DocType(_) => return Err(ParseError::ForbiddenXmlConstruct),
            Event::CData(_) => return Err(ParseError::Malformed),
            _ => {}
        }
        buf.clear();
    }

    if !root_seen || !path.is_empty() {
        return Err(ParseError::Malformed);
    }

    let form_code = required_non_empty(form_code, "Naglowek/KodFormularza")?;
    if form_code != "FA" {
        return Err(ParseError::InvalidField("Naglowek/KodFormularza"));
    }
    let system_code = required_non_empty(system_code, "Naglowek/KodFormularza/@kodSystemowy")?;
    if system_code != "FA (3)" {
        return Err(ParseError::InvalidField(
            "Naglowek/KodFormularza/@kodSystemowy",
        ));
    }
    let schema_version =
        required_non_empty(schema_version, "Naglowek/KodFormularza/@wersjaSchemy")?;
    if schema_version != "1-0E" {
        return Err(ParseError::InvalidField(
            "Naglowek/KodFormularza/@wersjaSchemy",
        ));
    }
    let variant = required_non_empty(variant_raw, "Naglowek/WariantFormularza")?
        .parse::<u8>()
        .map_err(|_| ParseError::InvalidField("Naglowek/WariantFormularza"))?;
    if variant != 3 {
        return Err(ParseError::InvalidField("Naglowek/WariantFormularza"));
    }
    let created_at = chrono::DateTime::parse_from_rfc3339(&required_non_empty(
        created_at_raw,
        "Naglowek/DataWytworzeniaFa",
    )?)
    .map_err(|_| ParseError::InvalidField("Naglowek/DataWytworzeniaFa"))?;

    let number = required_non_empty(number, "Fa/P_2")?;
    let issue_date = chrono::NaiveDate::parse_from_str(
        &required_non_empty(issue_date_raw, "Fa/P_1")?,
        "%Y-%m-%d",
    )
    .map_err(|_| ParseError::InvalidField("Fa/P_1"))?;
    let currency_raw = required_non_empty(currency_raw, "Fa/KodWaluty")?;
    let currency =
        CurrencyCode::parse(&currency_raw).map_err(|_| ParseError::InvalidField("Fa/KodWaluty"))?;
    let gross = parse_decimal(p15.as_deref(), "Fa/P_15")?;
    let seller_nip = required_non_empty(seller_nip, "Podmiot1/DaneIdentyfikacyjne/NIP")?;
    let seller_name = required_non_empty(seller_name, "Podmiot1/DaneIdentyfikacyjne/Nazwa")?;
    let buyer_identifier = build_buyer_identifier(
        buyer_nip,
        buyer_eu_country,
        buyer_eu_number,
        buyer_other_country,
        buyer_other_number,
        buyer_no_id,
    )?;
    let rodzaj_faktury = required_non_empty(rodzaj_faktury, "Fa/RodzajFaktury")?;
    if rodzaj_faktury.starts_with("KOR") && corrects.is_empty() {
        return Err(ParseError::MissingField("Fa/DaneFaKorygowanej"));
    }

    let (vat_buckets, net_total, vat_total) = build_vat_buckets(&amount_fields, currency)?;

    Ok(InvoiceParseOutcome {
        invoice: CanonicalInvoiceView {
            header: Fa3Header {
                form_code,
                system_code,
                schema_version,
                variant,
                created_at,
            },
            number,
            issue_date: Some(issue_date),
            currency,
            net: Money::new(net_total, currency),
            vat: Money::new(vat_total, currency),
            gross: Money::new(gross, currency),
            seller_nip,
            buyer_identifier,
            seller_name: Some(seller_name),
            buyer_name,
            rodzaj_faktury: Some(rodzaj_faktury),
            vat_buckets,
            corrects,
        },
        parser_version: env!("CARGO_PKG_VERSION").to_string(),
        unsupported_structures,
    })
}

fn capture_text(
    path: &[String],
    value: String,
    targets: CaptureTargets<'_>,
) -> Result<(), ParseError> {
    let leaf = path.last().map(String::as_str).unwrap_or_default();
    if path_is(path, &["Faktura", "Naglowek", "KodFormularza"]) {
        return set_once(targets.form_code, value, "Naglowek/KodFormularza");
    }
    if path_is(path, &["Faktura", "Naglowek", "WariantFormularza"]) {
        return set_once(targets.variant_raw, value, "Naglowek/WariantFormularza");
    }
    if path_is(path, &["Faktura", "Naglowek", "DataWytworzeniaFa"]) {
        return set_once(targets.created_at_raw, value, "Naglowek/DataWytworzeniaFa");
    }
    if path_is(path, &["Faktura", "Podmiot1", "DaneIdentyfikacyjne", "NIP"]) {
        return set_once(
            targets.seller_nip,
            value,
            "Podmiot1/DaneIdentyfikacyjne/NIP",
        );
    }
    if path_is(
        path,
        &["Faktura", "Podmiot1", "DaneIdentyfikacyjne", "Nazwa"],
    ) {
        return set_once(
            targets.seller_name,
            value,
            "Podmiot1/DaneIdentyfikacyjne/Nazwa",
        );
    }
    if path.len() == 4
        && path[0] == "Faktura"
        && path[1] == "Podmiot2"
        && path[2] == "DaneIdentyfikacyjne"
    {
        return match leaf {
            "NIP" => set_once(targets.buyer_nip, value, "Podmiot2/DaneIdentyfikacyjne/NIP"),
            "KodUE" => set_once(
                targets.buyer_eu_country,
                value,
                "Podmiot2/DaneIdentyfikacyjne/KodUE",
            ),
            "NrVatUE" => set_once(
                targets.buyer_eu_number,
                value,
                "Podmiot2/DaneIdentyfikacyjne/NrVatUE",
            ),
            "KodKraju" => set_once(
                targets.buyer_other_country,
                value,
                "Podmiot2/DaneIdentyfikacyjne/KodKraju",
            ),
            "NrID" => set_once(
                targets.buyer_other_number,
                value,
                "Podmiot2/DaneIdentyfikacyjne/NrID",
            ),
            "BrakID" => set_once(
                targets.buyer_no_id,
                value,
                "Podmiot2/DaneIdentyfikacyjne/BrakID",
            ),
            "Nazwa" => set_once(
                targets.buyer_name,
                value,
                "Podmiot2/DaneIdentyfikacyjne/Nazwa",
            ),
            _ => Ok(()),
        };
    }
    if path.len() == 3 && path[0] == "Faktura" && path[1] == "Fa" {
        return match leaf {
            "KodWaluty" => set_once(targets.currency_raw, value, "Fa/KodWaluty"),
            "P_1" => set_once(targets.issue_date_raw, value, "Fa/P_1"),
            "P_2" => set_once(targets.number, value, "Fa/P_2"),
            "P_15" => set_once(targets.p15, value, "Fa/P_15"),
            "RodzajFaktury" => set_once(targets.rodzaj_faktury, value, "Fa/RodzajFaktury"),
            field if amount_field_path(field).is_some() => {
                let field = amount_field_path(field).expect("matched amount field");
                if targets.amount_fields.insert(field, value).is_some() {
                    Err(ParseError::InvalidField(amount_path(field)))
                } else {
                    Ok(())
                }
            }
            _ => Ok(()),
        };
    }
    if path.len() == 4 && path[0] == "Faktura" && path[1] == "Fa" && path[2] == "DaneFaKorygowanej"
    {
        return match leaf {
            "NrFaKorygowanej" => set_once(
                targets.pending_corrected_number,
                value,
                "Fa/DaneFaKorygowanej/NrFaKorygowanej",
            ),
            "NrKSeF" => set_once(
                targets.pending_has_ksef,
                value,
                "Fa/DaneFaKorygowanej/NrKSeF",
            ),
            "NrKSeFFaKorygowanej" => set_once(
                targets.pending_corrected_ksef,
                value,
                "Fa/DaneFaKorygowanej/NrKSeFFaKorygowanej",
            ),
            "NrKSeFN" => set_once(
                targets.pending_no_ksef,
                value,
                "Fa/DaneFaKorygowanej/NrKSeFN",
            ),
            _ => Ok(()),
        };
    }
    Ok(())
}

fn build_buyer_identifier(
    nip: Option<String>,
    eu_country: Option<String>,
    eu_number: Option<String>,
    other_country: Option<String>,
    other_number: Option<String>,
    no_id: Option<String>,
) -> Result<BuyerIdentifier, ParseError> {
    let choices = usize::from(nip.is_some())
        + usize::from(eu_country.is_some() || eu_number.is_some())
        + usize::from(other_country.is_some() || other_number.is_some())
        + usize::from(no_id.is_some());
    if choices == 0 {
        return Err(ParseError::MissingField(
            "Podmiot2/DaneIdentyfikacyjne/identifier",
        ));
    }
    if choices != 1 {
        return Err(ParseError::InvalidField(
            "Podmiot2/DaneIdentyfikacyjne/identifier",
        ));
    }
    if let Some(value) = nip {
        return Ok(BuyerIdentifier::Nip(non_empty(
            value,
            "Podmiot2/DaneIdentyfikacyjne/NIP",
        )?));
    }
    if eu_country.is_some() || eu_number.is_some() {
        return Ok(BuyerIdentifier::VatEu {
            country_code: required_non_empty(eu_country, "Podmiot2/DaneIdentyfikacyjne/KodUE")?,
            number: required_non_empty(eu_number, "Podmiot2/DaneIdentyfikacyjne/NrVatUE")?,
        });
    }
    if let Some(number) = other_number {
        return Ok(BuyerIdentifier::Other {
            country_code: other_country,
            number: non_empty(number, "Podmiot2/DaneIdentyfikacyjne/NrID")?,
        });
    }
    if other_country.is_some() {
        return Err(ParseError::MissingField(
            "Podmiot2/DaneIdentyfikacyjne/NrID",
        ));
    }
    match no_id.as_deref() {
        Some("1") => Ok(BuyerIdentifier::NotProvided),
        Some(_) => Err(ParseError::InvalidField(
            "Podmiot2/DaneIdentyfikacyjne/BrakID",
        )),
        None => Err(ParseError::MissingField(
            "Podmiot2/DaneIdentyfikacyjne/identifier",
        )),
    }
}

fn build_vat_buckets(
    amount_fields: &BTreeMap<&'static str, String>,
    currency: CurrencyCode,
) -> Result<(Vec<VatBucket>, Decimal, Decimal), ParseError> {
    let pln = CurrencyCode::parse("PLN").expect("PLN is a valid currency code");
    let mut buckets = Vec::new();
    let mut net_total = Decimal::new(0, 2);
    let mut vat_total = Decimal::new(0, 2);

    for spec in VAT_BUCKET_SPECS {
        let net_raw = amount_fields.get(spec.net_field);
        let vat_raw = spec.vat_field.and_then(|field| amount_fields.get(field));
        let vat_pln_raw = spec
            .vat_pln_field
            .and_then(|field| amount_fields.get(field));
        if net_raw.is_none() {
            if spec.vat_field.filter(|_| vat_raw.is_some()).is_some() {
                return Err(ParseError::MissingField(amount_path(spec.net_field)));
            }
            if spec.vat_pln_field.is_some() && vat_pln_raw.is_some() {
                return Err(ParseError::MissingField(amount_path(spec.net_field)));
            }
            continue;
        }

        let net = parse_decimal(net_raw.map(String::as_str), amount_path(spec.net_field))?;
        let vat = match (spec.vat_field, vat_raw) {
            (Some(field), Some(raw)) => Some(parse_decimal(Some(raw), amount_path(field))?),
            (Some("P_14_5"), None) => None,
            (Some(field), None) => {
                return Err(ParseError::MissingField(amount_path(field)));
            }
            (None, None) => None,
            (None, Some(_)) => unreachable!("VAT field cannot exist without a spec"),
        };
        let vat_pln = match (spec.vat_pln_field, vat_pln_raw) {
            (Some(field), Some(raw)) => Some(parse_decimal(Some(raw), amount_path(field))?),
            _ => None,
        };
        net_total = net_total
            .checked_add(net)
            .ok_or(ParseError::DecimalOverflow("Fa/P_13_*"))?;
        if let Some(vat_amount) = vat {
            vat_total = vat_total
                .checked_add(vat_amount)
                .ok_or(ParseError::DecimalOverflow("Fa/P_14_*"))?;
        }
        buckets.push(VatBucket {
            kind: spec.kind,
            net: Money::new(net, currency),
            vat: vat.map(|amount| Money::new(amount, currency)),
            vat_pln: vat_pln.map(|amount| Money::new(amount, pln)),
        });
    }

    if buckets.is_empty() {
        return Err(ParseError::MissingField("Fa/P_13_*"));
    }
    Ok((buckets, net_total, vat_total))
}

fn require_fa3_namespace(
    resolution: &ResolveResult<'_>,
    root_seen: bool,
) -> Result<(), ParseError> {
    if matches!(
        resolution,
        ResolveResult::Bound(namespace) if namespace.as_ref() == FA3_NAMESPACE
    ) {
        Ok(())
    } else if root_seen {
        Err(ParseError::InvalidField("Faktura/namespace"))
    } else {
        Err(ParseError::InvalidField("Faktura/@xmlns"))
    }
}

fn read_header_attributes(
    element: &BytesStart<'_>,
    system_code: &mut Option<String>,
    schema_version: &mut Option<String>,
) -> Result<(), ParseError> {
    for attribute in element.attributes() {
        let attribute = attribute.map_err(|_| ParseError::Malformed)?;
        let value = std::str::from_utf8(attribute.value.as_ref())
            .map_err(|_| ParseError::Malformed)?
            .to_string();
        match attribute.key.as_ref() {
            b"kodSystemowy" => {
                set_once(system_code, value, "Naglowek/KodFormularza/@kodSystemowy")?
            }
            b"wersjaSchemy" => set_once(
                schema_version,
                value,
                "Naglowek/KodFormularza/@wersjaSchemy",
            )?,
            _ => {}
        }
    }
    Ok(())
}

fn unsupported_path(path: &[String]) -> Option<&'static str> {
    const UNSUPPORTED: &[(&[&str], &str)] = &[
        (&["Faktura", "Fa", "DodatkowyOpis"], "Fa/DodatkowyOpis"),
        (&["Faktura", "Fa", "FaWiersz"], "Fa/FaWiersz"),
        (&["Faktura", "Fa", "Rozliczenie"], "Fa/Rozliczenie"),
        (&["Faktura", "Fa", "Platnosc"], "Fa/Platnosc"),
        (
            &["Faktura", "Fa", "WarunkiTransakcji"],
            "Fa/WarunkiTransakcji",
        ),
        (&["Faktura", "Fa", "Zamowienie"], "Fa/Zamowienie"),
        (&["Faktura", "Zalacznik"], "Zalacznik"),
    ];
    UNSUPPORTED
        .iter()
        .find_map(|(candidate, label)| path_is(path, candidate).then_some(*label))
}

fn amount_field_path(field: &str) -> Option<&'static str> {
    match field {
        "P_13_1" => Some("P_13_1"),
        "P_14_1" => Some("P_14_1"),
        "P_14_1W" => Some("P_14_1W"),
        "P_13_2" => Some("P_13_2"),
        "P_14_2" => Some("P_14_2"),
        "P_14_2W" => Some("P_14_2W"),
        "P_13_3" => Some("P_13_3"),
        "P_14_3" => Some("P_14_3"),
        "P_14_3W" => Some("P_14_3W"),
        "P_13_4" => Some("P_13_4"),
        "P_14_4" => Some("P_14_4"),
        "P_14_4W" => Some("P_14_4W"),
        "P_13_5" => Some("P_13_5"),
        "P_14_5" => Some("P_14_5"),
        "P_13_6_1" => Some("P_13_6_1"),
        "P_13_6_2" => Some("P_13_6_2"),
        "P_13_6_3" => Some("P_13_6_3"),
        "P_13_7" => Some("P_13_7"),
        "P_13_8" => Some("P_13_8"),
        "P_13_9" => Some("P_13_9"),
        "P_13_10" => Some("P_13_10"),
        "P_13_11" => Some("P_13_11"),
        _ => None,
    }
}

fn amount_path(field: &'static str) -> &'static str {
    match field {
        "P_13_1" => "Fa/P_13_1",
        "P_14_1" => "Fa/P_14_1",
        "P_14_1W" => "Fa/P_14_1W",
        "P_13_2" => "Fa/P_13_2",
        "P_14_2" => "Fa/P_14_2",
        "P_14_2W" => "Fa/P_14_2W",
        "P_13_3" => "Fa/P_13_3",
        "P_14_3" => "Fa/P_14_3",
        "P_14_3W" => "Fa/P_14_3W",
        "P_13_4" => "Fa/P_13_4",
        "P_14_4" => "Fa/P_14_4",
        "P_14_4W" => "Fa/P_14_4W",
        "P_13_5" => "Fa/P_13_5",
        "P_14_5" => "Fa/P_14_5",
        "P_13_6_1" => "Fa/P_13_6_1",
        "P_13_6_2" => "Fa/P_13_6_2",
        "P_13_6_3" => "Fa/P_13_6_3",
        "P_13_7" => "Fa/P_13_7",
        "P_13_8" => "Fa/P_13_8",
        "P_13_9" => "Fa/P_13_9",
        "P_13_10" => "Fa/P_13_10",
        "P_13_11" => "Fa/P_13_11",
        _ => "Fa/amount",
    }
}

fn local_name(element: &BytesStart<'_>) -> String {
    String::from_utf8_lossy(element.local_name().as_ref()).into_owned()
}

fn path_is(path: &[String], expected: &[&str]) -> bool {
    path.len() == expected.len()
        && path
            .iter()
            .zip(expected)
            .all(|(actual, expected)| actual == expected)
}

fn set_once(
    slot: &mut Option<String>,
    value: String,
    path: &'static str,
) -> Result<(), ParseError> {
    if slot.replace(value).is_some() {
        Err(ParseError::InvalidField(path))
    } else {
        Ok(())
    }
}

fn non_empty(value: String, path: &'static str) -> Result<String, ParseError> {
    if value.is_empty() {
        Err(ParseError::InvalidField(path))
    } else {
        Ok(value)
    }
}

fn required_non_empty(value: Option<String>, path: &'static str) -> Result<String, ParseError> {
    non_empty(value.ok_or(ParseError::MissingField(path))?, path)
}

fn parse_decimal(raw: Option<&str>, path: &'static str) -> Result<Decimal, ParseError> {
    let raw = raw.ok_or(ParseError::MissingField(path))?;
    Decimal::from_str_exact(raw).map_err(|_| ParseError::InvalidDecimal(path))
}
