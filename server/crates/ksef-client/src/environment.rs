//! KSeF environment base URLs.

pub const ENV_KSEF_ENV: &str = "KSEFOLIO_KSEF_ENV";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KsefEnvironment {
    Test,
    Demo,
    Production,
}

impl KsefEnvironment {
    pub fn base_url(self) -> &'static str {
        match self {
            Self::Test => "https://api-test.ksef.mf.gov.pl/v2/",
            Self::Demo => "https://api-demo.ksef.mf.gov.pl/v2/",
            Self::Production => "https://api.ksef.mf.gov.pl/v2/",
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Test => "test",
            Self::Demo => "demo",
            Self::Production => "prd",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "test" => Some(Self::Test),
            "demo" => Some(Self::Demo),
            "prd" | "production" => Some(Self::Production),
            _ => None,
        }
    }

    pub fn from_env() -> Option<Self> {
        std::env::var(ENV_KSEF_ENV)
            .ok()
            .as_deref()
            .and_then(Self::parse)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn parses_prd_alias() {
        assert_eq!(
            KsefEnvironment::parse("prd"),
            Some(KsefEnvironment::Production)
        );
        assert_eq!(KsefEnvironment::parse("TEST"), Some(KsefEnvironment::Test));
        assert_eq!(KsefEnvironment::parse("nope"), None);
    }
}
