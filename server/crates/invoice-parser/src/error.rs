use thiserror::Error;

#[derive(Debug, Error, PartialEq, Eq)]
pub enum ParseError {
    #[error("forbidden xml construct")]
    ForbiddenXmlConstruct,
    #[error("input exceeds configured limits")]
    LimitsExceeded,
    #[error("missing required field at {0}")]
    MissingField(&'static str),
    #[error("invalid field at {0}")]
    InvalidField(&'static str),
    #[error("invalid decimal at {0}")]
    InvalidDecimal(&'static str),
    #[error("decimal total overflow at {0}")]
    DecimalOverflow(&'static str),
    #[error("malformed xml")]
    Malformed,
}
