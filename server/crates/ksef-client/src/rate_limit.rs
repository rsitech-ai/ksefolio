//! Retry-After mapping.

use std::time::Duration;

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct RetryDirective {
    pub after: Option<Duration>,
}

impl RetryDirective {
    pub fn from_headers(headers: &[(String, String)]) -> Self {
        let after = headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case("Retry-After"))
            .and_then(|(_, v)| v.trim().parse::<u64>().ok())
            .map(Duration::from_secs);
        Self { after }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_seconds() {
        let directive = RetryDirective::from_headers(&[("Retry-After".into(), "30".into())]);
        assert_eq!(directive.after, Some(Duration::from_secs(30)));
    }
}
