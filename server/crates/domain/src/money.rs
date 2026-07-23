//! Exact money types. Binary floating point is forbidden.

use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use std::fmt;

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum MoneyError {
    #[error("currency mismatch")]
    CurrencyMismatch,
    #[error("decimal overflow")]
    Overflow,
}

#[derive(Debug, thiserror::Error)]
#[error("invalid ISO 4217 currency code: {0}")]
pub struct InvalidCurrency(pub String);

/// ISO 4217 currency code stored as three ASCII uppercase letters.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(try_from = "String", into = "String")]
pub struct CurrencyCode([u8; 3]);

impl CurrencyCode {
    pub fn parse(value: &str) -> Result<Self, InvalidCurrency> {
        if value.len() == 3 && value.chars().all(|c| c.is_ascii_uppercase()) {
            let b = value.as_bytes();
            Ok(Self([b[0], b[1], b[2]]))
        } else {
            Err(InvalidCurrency(value.to_string()))
        }
    }

    pub fn as_str(&self) -> &str {
        std::str::from_utf8(&self.0).expect("ASCII currency")
    }
}

impl fmt::Debug for CurrencyCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

impl TryFrom<String> for CurrencyCode {
    type Error = InvalidCurrency;

    fn try_from(value: String) -> Result<Self, Self::Error> {
        Self::parse(&value)
    }
}

impl From<CurrencyCode> for String {
    fn from(value: CurrencyCode) -> Self {
        value.as_str().to_string()
    }
}

/// Money is an exact decimal plus an ISO 4217 code. Serialized as
/// `{"amount":"123.45","currency":"PLN"}` — amount is always a string.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Money {
    #[serde(with = "rust_decimal::serde::str")]
    amount: Decimal,
    currency: CurrencyCode,
}

impl Money {
    pub fn new(amount: Decimal, currency: CurrencyCode) -> Self {
        Self { amount, currency }
    }

    pub fn amount(self) -> Decimal {
        self.amount
    }

    pub fn currency(self) -> CurrencyCode {
        self.currency
    }

    pub fn checked_add(self, other: Self) -> Result<Self, MoneyError> {
        if self.currency != other.currency {
            return Err(MoneyError::CurrencyMismatch);
        }
        Ok(Self::new(
            self.amount
                .checked_add(other.amount)
                .ok_or(MoneyError::Overflow)?,
            self.currency,
        ))
    }

    pub fn checked_sub(self, other: Self) -> Result<Self, MoneyError> {
        if self.currency != other.currency {
            return Err(MoneyError::CurrencyMismatch);
        }
        Ok(Self::new(
            self.amount
                .checked_sub(other.amount)
                .ok_or(MoneyError::Overflow)?,
            self.currency,
        ))
    }

    pub fn is_zero(self) -> bool {
        self.amount.is_zero()
    }

    pub fn is_sign_negative(self) -> bool {
        self.amount.is_sign_negative()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn money_addition_requires_matching_currency() {
        let pln = CurrencyCode::parse("PLN").unwrap();
        let eur = CurrencyCode::parse("EUR").unwrap();
        assert_eq!(
            Money::new(Decimal::new(1010, 2), pln)
                .checked_add(Money::new(Decimal::new(220, 2), pln))
                .unwrap()
                .amount(),
            Decimal::new(1230, 2)
        );
        assert!(Money::new(Decimal::new(10, 0), pln)
            .checked_add(Money::new(Decimal::new(1, 0), eur))
            .is_err());
    }

    #[test]
    fn api_decimal_round_trips_as_string() {
        let value = Money::new(
            Decimal::new(12_345_678_901_234i64, 4),
            CurrencyCode::parse("PLN").unwrap(),
        );
        let json = serde_json::to_string(&value).unwrap();
        assert!(json.contains("\"1234567890.1234\""));
        assert_eq!(serde_json::from_str::<Money>(&json).unwrap(), value);
    }
}
