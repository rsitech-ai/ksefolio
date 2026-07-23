use sqlx::postgres::PgConnectOptions;
use std::str::FromStr;

pub fn destructive_test_database_url() -> String {
    let raw = std::env::var("KSEFOLIO_TEST_DATABASE_URL").ok();
    validate_destructive_test_database_url(raw.as_deref())
        .unwrap_or_else(|message| panic!("{message}"))
}

fn validate_destructive_test_database_url(raw: Option<&str>) -> Result<String, String> {
    let raw = raw.ok_or_else(|| {
        "KSEFOLIO_TEST_DATABASE_URL must be set explicitly; refusing destructive database reset"
            .to_string()
    })?;
    let options = PgConnectOptions::from_str(raw).map_err(|error| {
        format!(
            "KSEFOLIO_TEST_DATABASE_URL is not a valid PostgreSQL URL: {error}; refusing destructive database reset"
        )
    })?;
    let database = options.get_database().unwrap_or("<missing>");
    if !database.ends_with("_test") {
        return Err(format!(
            "KSEFOLIO_TEST_DATABASE_URL database name '{database}' must end with '_test'; refusing destructive database reset"
        ));
    }
    Ok(raw.to_string())
}

#[cfg(test)]
mod tests {
    use super::validate_destructive_test_database_url;

    #[test]
    fn missing_url_fails_closed() {
        let error = validate_destructive_test_database_url(None).unwrap_err();
        assert_eq!(
            error,
            "KSEFOLIO_TEST_DATABASE_URL must be set explicitly; refusing destructive database reset"
        );
    }

    #[test]
    fn malformed_url_fails_closed() {
        let error = validate_destructive_test_database_url(Some("definitely not a postgres URL"))
            .unwrap_err();
        assert!(
            error.starts_with("KSEFOLIO_TEST_DATABASE_URL is not a valid PostgreSQL URL:"),
            "{error}"
        );
        assert!(error.ends_with("; refusing destructive database reset"));
    }

    #[test]
    fn non_test_database_name_fails_closed() {
        let error = validate_destructive_test_database_url(Some(
            "postgres://user:password@127.0.0.1:5432/production",
        ))
        .unwrap_err();
        assert_eq!(
            error,
            "KSEFOLIO_TEST_DATABASE_URL database name 'production' must end with '_test'; refusing destructive database reset"
        );
    }
}
