use crate::OpenError;

/// Accept the original HTTP(S) authority before WHATWG normalization. Reject credentials,
/// control characters, and inputs that normalize from a different-looking host.
pub(crate) fn website_address(address: &str) -> Result<::url::Url, OpenError> {
    const MAX_URL_BYTES: usize = 16 * 1024;
    if address.len() > MAX_URL_BYTES || address.chars().any(char::is_control) {
        return Err(OpenError::InvalidWebsite);
    }
    let address = address.trim();
    let (scheme, rest) = address.split_once("://").ok_or(OpenError::InvalidWebsite)?;
    let authority = rest.split(['/', '?', '#']).next().unwrap_or_default();
    if !(scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
        || authority.is_empty()
        || authority.contains(['@', '\\'])
        || authority.chars().any(char::is_whitespace)
    {
        return Err(OpenError::InvalidWebsite);
    }
    let url = ::url::Url::parse(address).map_err(|_| OpenError::InvalidWebsite)?;
    if !url.has_host()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.port() == Some(0)
    {
        return Err(OpenError::InvalidWebsite);
    }
    Ok(url)
}

#[cfg(test)]
mod website_tests {
    use super::website_address;

    #[test]
    fn it_accepts_http_and_https_with_a_host_only() {
        for address in [
            " file:///tmp/fixture ",
            "https:///example.invalid",
            "https://a@b.invalid/",
            "https://a:b@c.invalid/",
            "https://ex ample.invalid/",
            "https://example.invalid:0/",
            "https://example.invalid:65536/",
            "https://example.invalid/\n",
            "https://example.invalid\\other.invalid",
        ] {
            assert!(website_address(address).is_err());
        }
        for address in [
            " HTTP://localhost:8080/ ",
            "https://[::1]:443/path",
            "https://example.invalid/a?b=c#section",
        ] {
            assert!(website_address(address).is_ok());
        }
    }
}
