//! SWIFT MT940 statement parser (bounded, synthetic-fixture oriented).

use crate::model::{
    BankStatementParser, DetectionScore, ImportError, ImportProfile, ParsedBankTransaction,
    ParsedStatement,
};
use ksefolio_domain::{CurrencyCode, Money};
use rust_decimal::Decimal;

#[derive(Debug, Default)]
pub struct Mt940Parser;

impl BankStatementParser for Mt940Parser {
    fn format_id(&self) -> &'static str {
        "mt940"
    }

    fn detect(&self, input: &[u8]) -> DetectionScore {
        let Ok(text) = std::str::from_utf8(input) else {
            return DetectionScore::NO;
        };
        if text.contains(":20:") && text.contains(":61:") {
            DetectionScore::CONFIDENT
        } else if text.contains(":61:") {
            DetectionScore::POSSIBLE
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
        let mut account_iban = None;
        let mut transactions = Vec::new();
        let mut pending: Option<ParsedBankTransaction> = None;
        let mut current_tag: Option<String> = None;
        let mut current_body = String::new();

        for raw_line in text.lines() {
            let line = raw_line.trim_end_matches('\r');
            if let Some(rest) = line.strip_prefix(':') {
                if let Some(tag) = current_tag.take() {
                    apply_tag(
                        &tag,
                        &current_body,
                        &mut account_iban,
                        &mut pending,
                        &mut transactions,
                    )?;
                }
                let (tag, body) = rest
                    .split_once(':')
                    .map(|(t, b)| (t.to_string(), b.to_string()))
                    .ok_or(ImportError::Malformed)?;
                current_tag = Some(tag);
                current_body = body;
            } else if current_tag.is_some() {
                if !current_body.is_empty() {
                    current_body.push(' ');
                }
                current_body.push_str(line);
            }
            if transactions.len() > 100_000 {
                return Err(ImportError::LimitsExceeded);
            }
        }
        if let Some(tag) = current_tag {
            apply_tag(
                &tag,
                &current_body,
                &mut account_iban,
                &mut pending,
                &mut transactions,
            )?;
        }
        if let Some(tx) = pending {
            transactions.push(tx);
        }

        Ok(ParsedStatement {
            account_iban,
            transactions,
        })
    }
}

fn apply_tag(
    tag: &str,
    body: &str,
    account_iban: &mut Option<String>,
    pending: &mut Option<ParsedBankTransaction>,
    transactions: &mut Vec<ParsedBankTransaction>,
) -> Result<(), ImportError> {
    match tag {
        "25" => {
            *account_iban = Some(body.trim().to_string());
        }
        "61" => {
            if let Some(tx) = pending.take() {
                transactions.push(tx);
            }
            *pending = Some(parse_field_61(body)?);
        }
        "86" => {
            if let Some(tx) = pending.as_mut() {
                let text = body.trim();
                if !text.is_empty() {
                    tx.remittance = Some(text.to_string());
                    // ponytail: first token after remittance treated as counterparty name ceiling;
                    // upgrade: structured :86: subfields / bank-specific profiles.
                    let parts: Vec<_> = text.split_whitespace().collect();
                    if parts.len() > 1 && tx.counterparty_name.is_none() {
                        tx.counterparty_name = Some(parts[1..].join(" "));
                    }
                }
            }
        }
        _ => {}
    }
    Ok(())
}

/// `:61:YYMMDD[MMDD]C/DamountN...//reference`
fn parse_field_61(body: &str) -> Result<ParsedBankTransaction, ImportError> {
    let body = body.trim();
    if body.len() < 11 {
        return Err(ImportError::Malformed);
    }
    let booking = format_mt_date(&body[0..6])?;
    let mut idx = 6;
    // Optional value date MMDD
    if body.len() >= 10
        && body.as_bytes().get(6).is_some_and(|b| b.is_ascii_digit())
        && body.as_bytes().get(7).is_some_and(|b| b.is_ascii_digit())
        && body.as_bytes().get(8).is_some_and(|b| b.is_ascii_digit())
        && body.as_bytes().get(9).is_some_and(|b| b.is_ascii_digit())
    {
        idx = 10;
    }
    let credit = match body.as_bytes().get(idx).copied() {
        Some(b'C') | Some(b'c') => true,
        Some(b'D') | Some(b'd') => false,
        // RC / RD reversals
        Some(b'R') | Some(b'r') => {
            idx += 1;
            match body.as_bytes().get(idx).copied() {
                Some(b'C') | Some(b'c') => false, // reverse credit => debit effect
                Some(b'D') | Some(b'd') => true,
                _ => return Err(ImportError::Malformed),
            }
        }
        _ => return Err(ImportError::Malformed),
    };
    idx += 1;
    // Optional funds code letter before amount
    if body
        .as_bytes()
        .get(idx)
        .is_some_and(|b| b.is_ascii_alphabetic())
    {
        idx += 1;
    }
    let amount_end = body[idx..]
        .find(|c: char| c.is_ascii_alphabetic())
        .map(|i| idx + i)
        .unwrap_or(body.len());
    let amount_raw = body[idx..amount_end].replace(',', ".");
    let decimal = Decimal::from_str_exact(&amount_raw).map_err(|_| ImportError::Malformed)?;
    let currency = CurrencyCode::parse("PLN").map_err(|_| ImportError::Malformed)?;
    let source_reference = body
        .find("//")
        .map(|i| body[i + 2..].trim().to_string())
        .filter(|s| !s.is_empty());

    Ok(ParsedBankTransaction {
        amount: Money::new(decimal, currency),
        booking_date: booking,
        value_date: None,
        source_reference,
        counterparty_name: None,
        counterparty_iban: None,
        remittance: None,
        credit,
    })
}

fn format_mt_date(yymmdd: &str) -> Result<String, ImportError> {
    if yymmdd.len() != 6 || !yymmdd.chars().all(|c| c.is_ascii_digit()) {
        return Err(ImportError::Malformed);
    }
    let yy: u32 = yymmdd[0..2].parse().map_err(|_| ImportError::Malformed)?;
    let year = if yy >= 70 { 1900 + yy } else { 2000 + yy };
    Ok(format!("{year}-{}-{}", &yymmdd[2..4], &yymmdd[4..6]))
}
