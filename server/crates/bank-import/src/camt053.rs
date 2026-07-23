//! ISO 20022 CAMT.053 parser (bounded, synthetic-fixture oriented).

use crate::model::{
    BankStatementParser, DetectionScore, ImportError, ImportProfile, ParsedBankTransaction,
    ParsedStatement,
};
use ksefolio_domain::{CurrencyCode, Money};
use quick_xml::escape::unescape;
use quick_xml::events::Event;
use quick_xml::Reader;
use rust_decimal::Decimal;

#[derive(Debug, Default)]
pub struct Camt053Parser;

impl BankStatementParser for Camt053Parser {
    fn format_id(&self) -> &'static str {
        "camt.053"
    }

    fn detect(&self, input: &[u8]) -> DetectionScore {
        let Ok(text) = std::str::from_utf8(input) else {
            return DetectionScore::NO;
        };
        if text.contains("BkToCstmrStmt") || text.contains("camt.053") {
            DetectionScore::CONFIDENT
        } else {
            DetectionScore::NO
        }
    }

    fn parse(
        &self,
        input: &[u8],
        _profile: &ImportProfile,
    ) -> Result<ParsedStatement, ImportError> {
        if input.len() > 32 * 1024 * 1024 {
            return Err(ImportError::LimitsExceeded);
        }
        let text = std::str::from_utf8(input).map_err(|_| ImportError::Malformed)?;
        if text.contains("<!DOCTYPE") || text.contains("<!ENTITY") {
            return Err(ImportError::ForbiddenXmlConstruct);
        }

        let mut reader = Reader::from_reader(input);
        reader.config_mut().trim_text(true);
        let mut buf = Vec::new();
        let mut path: Vec<String> = Vec::new();
        let mut account_iban = None;
        let mut transactions = Vec::new();

        let mut amt: Option<String> = None;
        let mut ccy: Option<String> = None;
        let mut credit = true;
        let mut booking = None;
        let mut value = None;
        let mut acct_svcr_ref = None;
        let mut counterparty_name = None;
        let mut counterparty_iban = None;
        let mut remittance = None;
        let mut in_ntry = false;
        let mut in_rltd = false;

        loop {
            match reader.read_event_into(&mut buf) {
                Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                    let name = local_name(e.name().as_ref());
                    if name == "Ntry" {
                        in_ntry = true;
                        amt = None;
                        ccy = None;
                        credit = true;
                        booking = None;
                        value = None;
                        acct_svcr_ref = None;
                        counterparty_name = None;
                        counterparty_iban = None;
                        remittance = None;
                    }
                    if name == "RltdPties" {
                        in_rltd = true;
                    }
                    // Capture currency from Amt attribute when present.
                    if name == "Amt" {
                        for attr in e.attributes().flatten() {
                            if attr.key.as_ref() == b"Ccy" {
                                ccy = Some(String::from_utf8_lossy(&attr.value).into_owned());
                            }
                        }
                    }
                    path.push(name);
                }
                Ok(Event::End(e)) => {
                    let name = local_name(e.name().as_ref());
                    if name == "RltdPties" {
                        in_rltd = false;
                    }
                    if name == "Ntry" && in_ntry {
                        let amount_raw = amt.clone().ok_or(ImportError::Malformed)?;
                        let currency = CurrencyCode::parse(ccy.as_deref().unwrap_or("PLN"))
                            .map_err(|_| ImportError::Malformed)?;
                        let decimal = Decimal::from_str_exact(&amount_raw)
                            .map_err(|_| ImportError::Malformed)?;
                        transactions.push(ParsedBankTransaction {
                            amount: Money::new(decimal, currency),
                            booking_date: booking.clone().unwrap_or_default(),
                            value_date: value.clone(),
                            source_reference: acct_svcr_ref.clone(),
                            counterparty_name: counterparty_name.clone(),
                            counterparty_iban: counterparty_iban.clone(),
                            remittance: remittance.clone(),
                            credit,
                        });
                        if transactions.len() > 100_000 {
                            return Err(ImportError::LimitsExceeded);
                        }
                        in_ntry = false;
                    }
                    if path.last().map(String::as_str) == Some(name.as_str()) {
                        path.pop();
                    }
                }
                Ok(Event::Text(t)) => {
                    let decoded = t.decode().map_err(|_| ImportError::Malformed)?;
                    let value_text = unescape(&decoded)
                        .map_err(|_| ImportError::Malformed)?
                        .to_string();
                    let leaf = path.last().map(String::as_str).unwrap_or("");
                    match leaf {
                        "IBAN" if !in_ntry => account_iban = Some(value_text),
                        "IBAN" if in_rltd => counterparty_iban = Some(value_text),
                        "Amt" if in_ntry => amt = Some(value_text),
                        "CdtDbtInd" if in_ntry => credit = value_text == "CRDT",
                        "AcctSvcrRef" if in_ntry => acct_svcr_ref = Some(value_text),
                        "Nm" if in_rltd => counterparty_name = Some(value_text),
                        "Ustrd" if in_ntry => remittance = Some(value_text),
                        "Dt" if in_ntry && path.iter().any(|p| p == "BookgDt") => {
                            booking = Some(value_text);
                        }
                        "Dt" if in_ntry && path.iter().any(|p| p == "ValDt") => {
                            value = Some(value_text);
                        }
                        _ => {}
                    }
                }
                Ok(Event::Eof) => break,
                Ok(Event::DocType(_)) => return Err(ImportError::ForbiddenXmlConstruct),
                Err(_) => return Err(ImportError::Malformed),
                _ => {}
            }
            buf.clear();
        }

        Ok(ParsedStatement {
            account_iban,
            transactions,
        })
    }
}

fn local_name(raw: &[u8]) -> String {
    let s = String::from_utf8_lossy(raw);
    s.rsplit(':').next().unwrap_or(&s).to_string()
}
