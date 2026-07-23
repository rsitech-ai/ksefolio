//! `X-System-Warning` header parsing.

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SystemWarning {
    pub code: String,
    pub message: String,
}

impl SystemWarning {
    /// Parse headers shaped like `[CODE]: message` (KSeF convention).
    pub fn parse_headers(headers: &[(String, String)]) -> Vec<Self> {
        headers
            .iter()
            .filter(|(k, _)| k.eq_ignore_ascii_case("X-System-Warning"))
            .flat_map(|(_, v)| Self::parse_value(v))
            .collect()
    }

    pub fn parse_value(value: &str) -> Vec<Self> {
        // Multiple warnings may be comma-separated; keep parsing tolerant.
        value
            .split(',')
            .map(str::trim)
            .filter(|part| !part.is_empty())
            .map(|part| {
                if let Some(rest) = part.strip_prefix('[') {
                    if let Some((code, message)) = rest.split_once("]:") {
                        return Self {
                            code: code.trim().to_string(),
                            message: message.trim().to_string(),
                        };
                    }
                }
                Self {
                    code: "UNKNOWN".into(),
                    message: part.to_string(),
                }
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_bracket_code() {
        let warnings = SystemWarning::parse_value("[KEY_ROTATION]: refresh keys");
        assert_eq!(warnings[0].code, "KEY_ROTATION");
        assert_eq!(warnings[0].message, "refresh keys");
    }
}
