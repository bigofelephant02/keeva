use super::SystemProxySettings;

#[cfg(target_os = "linux")]
pub(super) fn read_system_proxy_settings() -> Option<SystemProxySettings> {
    let env_var = |upper: &str, lower: &str| {
        std::env::var(upper)
            .ok()
            .filter(|v| !v.trim().is_empty())
            .or_else(|| std::env::var(lower).ok().filter(|v| !v.trim().is_empty()))
    };
    let https_proxy = env_var("HTTPS_PROXY", "https_proxy");
    let all_proxy = env_var("ALL_PROXY", "all_proxy");
    let no_proxy = env_var("NO_PROXY", "no_proxy");
    let settings = parse_env_proxy_settings(
        https_proxy.as_deref(),
        all_proxy.as_deref(),
        no_proxy.as_deref(),
    );
    (settings.https_proxy.is_some() || settings.socks_proxy.is_some()).then_some(settings)
}

pub(super) fn parse_env_proxy_settings(
    https_proxy: Option<&str>,
    all_proxy: Option<&str>,
    no_proxy: Option<&str>,
) -> SystemProxySettings {
    let mut https = None;
    let mut socks = None;
    for raw in [https_proxy, all_proxy].into_iter().flatten() {
        let Some((scheme, host, port)) = parse_proxy_url(raw) else {
            continue;
        };
        match scheme {
            ProxyScheme::Http | ProxyScheme::Https => {
                if https.is_none() {
                    https = Some((host, port));
                }
            }
            ProxyScheme::Socks5 => {
                if socks.is_none() {
                    socks = Some((host, port));
                }
            }
        }
    }
    let exceptions = no_proxy
        .unwrap_or("")
        .split(',')
        .map(str::trim)
        .filter(|entry| !entry.is_empty())
        .take(256)
        .map(str::to_owned)
        .collect();
    SystemProxySettings {
        https_proxy: https,
        socks_proxy: socks,
        exceptions,
        exclude_simple_hostnames: false,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ProxyScheme {
    Http,
    Https,
    Socks5,
}

fn parse_proxy_url(raw: &str) -> Option<(ProxyScheme, String, u16)> {
    if raw.bytes().any(|b| b.is_ascii_control()) {
        return None;
    }
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.bytes().any(|b| b.is_ascii_whitespace()) {
        return None;
    }
    let (scheme_str, rest) = trimmed.split_once("://")?;
    let (scheme, default_port) = match scheme_str.to_ascii_lowercase().as_str() {
        "http" => (ProxyScheme::Http, 8080u16),
        "https" => (ProxyScheme::Https, 443u16),
        "socks5" | "socks5h" => (ProxyScheme::Socks5, 1080u16),
        _ => return None,
    };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or(rest);
    if authority.is_empty() {
        return None;
    }
    let host_port = authority
        .rsplit_once('@')
        .map(|(_, hp)| hp)
        .unwrap_or(authority);
    if host_port.is_empty() {
        return None;
    }
    let (host, raw_port) = if let Some(bracketed) = host_port.strip_prefix('[') {
        let (ipv6, suffix) = bracketed.split_once(']')?;
        ipv6.parse::<std::net::Ipv6Addr>().ok()?;
        let port = if suffix.is_empty() {
            None
        } else {
            Some(suffix.strip_prefix(':')?)
        };
        (ipv6, port)
    } else {
        let (host, port) = host_port
            .split_once(':')
            .map(|(h, p)| (h, Some(p)))
            .unwrap_or((host_port, None));
        if host.is_empty()
            || !host
                .bytes()
                .all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, b'.' | b'-' | b'_'))
        {
            return None;
        }
        (host, port)
    };
    let port = match raw_port {
        Some(raw_p) if !raw_p.is_empty() && raw_p.bytes().all(|ch| ch.is_ascii_digit()) => {
            raw_p.parse::<u16>().ok().filter(|p| *p > 0)?
        }
        Some(_) => return None,
        None => default_port,
    };
    Some((scheme, host.to_owned(), port))
}

#[cfg(test)]
mod tests {
    use super::super::{select_proxy_for_url, should_bypass_proxy};
    use super::*;
    use ureq::ProxyProtocol;

    #[test]
    fn parses_https_and_socks5_env_proxies_with_default_and_explicit_ports() {
        let settings = parse_env_proxy_settings(
            Some("http://proxy.synthetic.invalid:8443/ignored"),
            Some("socks5h://socks.synthetic.invalid"),
            Some(" localhost, .corp.internal , 192.168.0.0/16 "),
        );
        assert_eq!(
            settings.https_proxy,
            Some(("proxy.synthetic.invalid".into(), 8443))
        );
        assert_eq!(
            settings.socks_proxy,
            Some(("socks.synthetic.invalid".into(), 1080))
        );
        assert_eq!(
            settings.exceptions,
            vec!["localhost", ".corp.internal", "192.168.0.0/16"]
        );

        let selected = select_proxy_for_url("https://api.dropboxapi.com/oauth2/token", &settings)
            .expect("expected HTTPS CONNECT proxy");
        assert_eq!(selected.protocol(), ProxyProtocol::Http);
        assert_eq!(selected.port(), 8443);

        assert!(should_bypass_proxy(
            "localhost",
            &settings.exceptions,
            false
        ));
        assert!(should_bypass_proxy(
            "dav.corp.internal",
            &settings.exceptions,
            false
        ));
        assert!(should_bypass_proxy(
            "192.168.10.20",
            &settings.exceptions,
            false
        ));
    }

    #[test]
    fn parses_ipv6_proxy_credentials_and_all_proxy_socks5_fallback() {
        let settings = parse_env_proxy_settings(
            Some("https://user:synthetic@proxy.synthetic.invalid"),
            Some("socks5://[::1]:1081"),
            Some("[::1], *.local"),
        );
        assert_eq!(
            settings.https_proxy,
            Some(("proxy.synthetic.invalid".into(), 443))
        );
        assert_eq!(settings.socks_proxy, Some(("::1".into(), 1081)));
        assert!(select_proxy_for_url("https://[::1]/dav", &settings).is_none());
        assert!(select_proxy_for_url("https://nas.local/dav", &settings).is_none());

        let socks_only = parse_env_proxy_settings(None, Some("socks5h://[::1]:1081"), None);
        let selected = select_proxy_for_url("https://api.dropboxapi.com/oauth2/token", &socks_only)
            .expect("expected SOCKS5h proxy");
        assert_eq!(selected.protocol(), ProxyProtocol::Socks5h);
        assert_eq!(selected.host(), "[::1]");
        assert_eq!(selected.port(), 1081);
    }

    #[test]
    fn rejects_invalid_proxy_urls_and_ports() {
        for raw in [
            "",
            "proxy.synthetic.invalid:8080",
            "ftp://proxy.synthetic.invalid:21",
            "http://proxy.synthetic.invalid:0",
            "http://proxy.synthetic.invalid:65536",
            "http://proxy.synthetic.invalid:abc",
            "http://[::1:8080",
            "http://proxy.synthetic.invalid:8080\n",
            "http://",
        ] {
            let settings = parse_env_proxy_settings(Some(raw), None, None);
            assert!(
                settings.https_proxy.is_none() && settings.socks_proxy.is_none(),
                "expected invalid proxy {raw:?} to be rejected"
            );
        }
    }
}
