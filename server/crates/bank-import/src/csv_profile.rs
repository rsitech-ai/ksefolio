//! Profile-driven CSV bank statement parser.

use crate::model::{
    BankStatementParser, CsvColumnMap, DetectionScore, ImportError, ImportProfile,
    ParsedBankTransaction, ParsedStatement,
};
use ksefolio_domain::{CurrencyCode, Money};
use rust_decimal::Decimal;

#[derive(Debug, Default)]
pub struct CsvProfileParser;

impl BankStatementParser for CsvProfileParser {
    fn format_id(&self) -> &'static str {
        "csv"
    }

    fn detect(&self, input: &[u8]) -> DetectionScore {
        let Ok(text) = std::str::from_utf8(input) else {
            return DetectionScore::NO;
        };
        if text.contains(',') || text.contains(';') {
            DetectionScore::POSSIBLE
        } else {
            DetectionScore::NO
        }
    }

    fn parse(&self, input: &[u8], profile: &ImportProfile) -> Result<ParsedStatement, ImportError> {
        if input.len() > 32 * 1024 * 1024 {
            return Err(ImportError::LimitsExceeded);
        }
        let text = std::str::from_utf8(input).map_err(|_| ImportError::Malformed)?;
        let columns = profile.csv.as_ref().ok_or(ImportError::Unsupported)?;
        parse_with_map(text, columns)
    }
}

pub fn parse_with_map(text: &str, columns: &CsvColumnMap) -> Result<ParsedStatement, ImportError> {
    let delimiter = columns.delimiter.chars().next().unwrap_or(',');
    let mut lines = text.lines().filter(|l| !l.trim().is_empty());
    let header_line = if columns.has_header {
        lines.next().ok_or(ImportError::Malformed)?
    } else {
        return Err(ImportError::Malformed);
    };
    let headers: Vec<String> = split_csv_line(header_line, delimiter)
        .into_iter()
        .map(|h| h.trim().to_string())
        .collect();

    let idx =
        |name: &str| -> Option<usize> { headers.iter().position(|h| h.eq_ignore_ascii_case(name)) };
    let cols = &columns.columns;
    let booking_i = idx(&cols.booking_date).ok_or(ImportError::Malformed)?;
    let amount_i = idx(&cols.amount).ok_or(ImportError::Malformed)?;
    let currency_i = cols.currency.as_ref().and_then(|c| idx(c));
    let side_i = cols.credit_debit.as_ref().and_then(|c| idx(c));
    let ref_i = cols.reference.as_ref().and_then(|c| idx(c));
    let rem_i = cols.remittance.as_ref().and_then(|c| idx(c));
    let name_i = cols.counterparty_name.as_ref().and_then(|c| idx(c));
    let iban_i = cols.counterparty_iban.as_ref().and_then(|c| idx(c));
    let account_i = cols.account_iban.as_ref().and_then(|c| idx(c));

    let mut account_iban = None;
    let mut transactions = Vec::new();
    for line in lines {
        let cells = split_csv_line(line, delimiter);
        let get = |i: Option<usize>| -> Option<String> {
            i.and_then(|i| cells.get(i).map(|s| s.trim().to_string()))
                .filter(|s| !s.is_empty())
        };
        let booking = cells
            .get(booking_i)
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .ok_or(ImportError::Malformed)?;
        let amount_raw = cells
            .get(amount_i)
            .map(|s| s.trim().replace(',', "."))
            .ok_or(ImportError::Malformed)?;
        let decimal = Decimal::from_str_exact(&amount_raw).map_err(|_| ImportError::Malformed)?;
        let ccy = get(currency_i).unwrap_or_else(|| "PLN".into());
        let currency = CurrencyCode::parse(&ccy).map_err(|_| ImportError::Malformed)?;
        let side = get(side_i).unwrap_or_else(|| "C".into());
        let credit = columns
            .credit_values
            .iter()
            .any(|v| v.eq_ignore_ascii_case(&side))
            || (!columns
                .debit_values
                .iter()
                .any(|v| v.eq_ignore_ascii_case(&side))
                && side.eq_ignore_ascii_case("C"));

        if let Some(acct) = get(account_i) {
            account_iban = Some(acct);
        }

        transactions.push(ParsedBankTransaction {
            amount: Money::new(decimal, currency),
            booking_date: booking,
            value_date: None,
            source_reference: get(ref_i),
            counterparty_name: get(name_i),
            counterparty_iban: get(iban_i),
            remittance: get(rem_i),
            credit,
        });
        if transactions.len() > 100_000 {
            return Err(ImportError::LimitsExceeded);
        }
    }

    Ok(ParsedStatement {
        account_iban,
        transactions,
    })
}

/// ponytail: naive CSV split (no escaped-quote nesting). Ceiling: quotes containing
/// delimiter; upgrade: `csv` crate when bank exports need nested quotes.
fn split_csv_line(line: &str, delimiter: char) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut in_quotes = false;
    let mut chars = line.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '"' => {
                if in_quotes && chars.peek() == Some(&'"') {
                    cur.push('"');
                    chars.next();
                } else {
                    in_quotes = !in_quotes;
                }
            }
            c if c == delimiter && !in_quotes => {
                out.push(std::mem::take(&mut cur));
            }
            c => cur.push(c),
        }
    }
    out.push(cur);
    out
}

impl CsvColumnMap {
    pub fn from_profile_json(json: &str) -> Result<Self, ImportError> {
        serde_json::from_str(json).map_err(|_| ImportError::Malformed)
    }
}
