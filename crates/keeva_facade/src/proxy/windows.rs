use super::SystemProxySettings;

fn parse_winhttp_proxy_config(proxy: Option<&str>, bypass: Option<&str>) -> SystemProxySettings {
    let mut https = None;
    let mut http = None;
    let mut unprefixed = None;
    let mut socks = None;
    for token in proxy
        .unwrap_or("")
        .split(|c: char| c == ';' || c.is_whitespace())
    {
        let (scheme, address) = token.split_once('=').unwrap_or(("", token));
        let address = match address.split_once("://") {
            Some((transport, address))
                if transport.eq_ignore_ascii_case("http")
                    && !scheme.eq_ignore_ascii_case("socks") =>
            {
                address
            }
            Some(_) => continue,
            None => address,
        };
        let (slot, default_port) = match scheme.to_ascii_lowercase().as_str() {
            "https" => (&mut https, Some(80)),
            "http" => (&mut http, Some(80)),
            "" => (&mut unprefixed, Some(80)),
            "socks" => (&mut socks, Some(1080)),
            _ => continue,
        };
        if slot.is_none() {
            *slot = parse_winhttp_proxy_address(address, default_port);
        }
    }
    SystemProxySettings {
        https_proxy: https.or(http).or(unprefixed),
        socks_proxy: socks,
        exceptions: bypass
            .unwrap_or("")
            .split(|c: char| c == ';' || c.is_whitespace())
            .filter(|rule| !rule.is_empty())
            .take(256)
            .map(str::to_owned)
            .collect(),
        exclude_simple_hostnames: false,
    }
}

fn parse_winhttp_proxy_address(address: &str, default_port: Option<u16>) -> Option<(String, u16)> {
    let (host, raw_port) = if let Some(bracketed) = address.strip_prefix('[') {
        let (host, suffix) = bracketed.split_once(']')?;
        host.parse::<std::net::Ipv6Addr>().ok()?;
        let port = if suffix.is_empty() {
            None
        } else {
            Some(suffix.strip_prefix(':')?)
        };
        (host, port)
    } else {
        let (host, port) = address
            .split_once(':')
            .map(|(host, port)| (host, Some(port)))
            .unwrap_or((address, None));
        if !host
            .bytes()
            .all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, b'.' | b'-' | b'_'))
        {
            return None;
        }
        (host, port)
    };
    if host.is_empty() {
        return None;
    }
    let port = match raw_port {
        Some(raw) if !raw.is_empty() && raw.bytes().all(|ch| ch.is_ascii_digit()) => {
            raw.parse::<u16>().ok().filter(|port| *port > 0)?
        }
        Some(_) => return None,
        None => default_port?,
    };
    Some((host.to_owned(), port))
}

#[cfg(target_os = "windows")]
pub(super) use ffi::read_system_proxy_settings;

#[cfg(target_os = "windows")]
mod ffi {
    use std::ffi::c_void;

    use super::{SystemProxySettings, parse_winhttp_proxy_config};

    const MAX_PROXY_STRING_UNITS: usize = 32_768;

    #[repr(C)]
    struct WinHttpCurrentUserIeProxyConfig {
        auto_detect: i32,
        auto_config_url: *mut u16,
        proxy: *mut u16,
        proxy_bypass: *mut u16,
    }

    #[link(name = "winhttp")]
    unsafe extern "system" {
        fn WinHttpGetIEProxyConfigForCurrentUser(
            config: *mut WinHttpCurrentUserIeProxyConfig,
        ) -> i32;
    }

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GlobalFree(memory: *mut c_void) -> *mut c_void;
    }

    impl Drop for WinHttpCurrentUserIeProxyConfig {
        fn drop(&mut self) {
            for ptr in [self.auto_config_url, self.proxy, self.proxy_bypass] {
                if !ptr.is_null() {
                    // SAFETY: WinHTTP allocates these strings separately and requires GlobalFree.
                    unsafe { GlobalFree(ptr.cast()) };
                }
            }
        }
    }

    unsafe fn read_utf16_string(ptr: *const u16) -> Option<String> {
        if ptr.is_null() {
            return None;
        }
        for len in 0..MAX_PROXY_STRING_UNITS {
            // SAFETY: The caller provides a live, NUL-terminated WinHTTP string allocation.
            if unsafe { *ptr.add(len) } == 0 {
                // SAFETY: All `len` units before the terminator belong to the same allocation.
                let units = unsafe { std::slice::from_raw_parts(ptr, len) };
                return String::from_utf16(units).ok();
            }
        }
        None
    }

    pub(crate) fn read_system_proxy_settings() -> Option<SystemProxySettings> {
        let mut config = WinHttpCurrentUserIeProxyConfig {
            auto_detect: 0,
            auto_config_url: std::ptr::null_mut(),
            proxy: std::ptr::null_mut(),
            proxy_bypass: std::ptr::null_mut(),
        };
        // SAFETY: `config` has the Windows ABI layout and remains valid throughout the call.
        if unsafe { WinHttpGetIEProxyConfigForCurrentUser(&mut config) } == 0 {
            return None;
        }
        // TODO: PAC/WPAD needs URL-specific WinHttpGetProxyForUrl; only static proxy is supported.
        // SAFETY: Both pointers are NULL or NUL-terminated WinHTTP allocations owned by `config`.
        let (proxy, bypass) = unsafe {
            (
                read_utf16_string(config.proxy),
                read_utf16_string(config.proxy_bypass),
            )
        };
        Some(parse_winhttp_proxy_config(
            proxy.as_deref(),
            bypass.as_deref(),
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::super::{select_proxy_for_url, should_bypass_proxy};
    use super::*;
    use ureq::ProxyProtocol;

    #[test]
    fn windows_proxy_config_prefers_https_then_http_then_unprefixed() {
        let settings = parse_winhttp_proxy_config(
            Some(
                "plain.synthetic.invalid:8000;http=http.synthetic.invalid:8080 HTTPS=https.synthetic.invalid:8443;socks=socks.synthetic.invalid:1081",
            ),
            None,
        );
        assert_eq!(
            settings.https_proxy,
            Some(("https.synthetic.invalid".into(), 8443))
        );
        assert_eq!(
            settings.socks_proxy,
            Some(("socks.synthetic.invalid".into(), 1081))
        );
        let settings = parse_winhttp_proxy_config(
            Some("plain.synthetic.invalid:8000;http=http.synthetic.invalid:8080"),
            None,
        );
        assert_eq!(
            settings.https_proxy,
            Some(("http.synthetic.invalid".into(), 8080))
        );
        let settings = parse_winhttp_proxy_config(Some("plain.synthetic.invalid:8000"), None);
        assert_eq!(
            settings.https_proxy,
            Some(("plain.synthetic.invalid".into(), 8000))
        );
    }

    #[test]
    fn windows_proxy_config_parses_bracketed_ipv6_and_default_socks_port() {
        let settings =
            parse_winhttp_proxy_config(Some("https=[2001:db8::1]:8443;socks=[::1]"), None);
        assert_eq!(settings.https_proxy, Some(("2001:db8::1".into(), 8443)));
        assert_eq!(settings.socks_proxy, Some(("::1".into(), 1080)));
        let settings = parse_winhttp_proxy_config(Some("socks=socks.synthetic.invalid"), None);
        assert_eq!(
            settings.socks_proxy,
            Some(("socks.synthetic.invalid".into(), 1080))
        );
        let selected = select_proxy_for_url("https://api.synthetic.invalid/", &settings)
            .expect("expected Windows SOCKS5h proxy");
        assert_eq!(selected.protocol(), ProxyProtocol::Socks5h);
        assert!(!selected.resolve_target());
    }

    #[test]
    fn windows_proxy_config_accepts_default_http_ports_and_http_uri_prefix() {
        for (proxy, host, port) in [
            ("proxy.synthetic.invalid", "proxy.synthetic.invalid", 80),
            (
                "https=proxy.synthetic.invalid",
                "proxy.synthetic.invalid",
                80,
            ),
            (
                "http=proxy.synthetic.invalid",
                "proxy.synthetic.invalid",
                80,
            ),
            ("[2001:db8::1]", "2001:db8::1", 80),
            (
                "http://proxy.synthetic.invalid:8080",
                "proxy.synthetic.invalid",
                8080,
            ),
            (
                "https=HtTp://proxy.synthetic.invalid",
                "proxy.synthetic.invalid",
                80,
            ),
        ] {
            let settings = parse_winhttp_proxy_config(Some(proxy), None);
            assert_eq!(settings.https_proxy, Some((host.into(), port)));
            let selected = select_proxy_for_url("https://api.synthetic.invalid/", &settings)
                .expect("configured HTTP proxy must not silently use a direct connection");
            assert_eq!(selected.protocol(), ProxyProtocol::Http);
        }
    }

    #[test]
    fn windows_proxy_config_rejects_malformed_addresses_and_ports() {
        for address in [
            "proxy.synthetic.invalid:0",
            "proxy.synthetic.invalid:65536",
            "proxy.synthetic.invalid:-1",
            "proxy.synthetic.invalid:+80",
            "proxy.synthetic.invalid:port",
            "proxy.synthetic.invalid:",
            ":8080",
            "2001:db8::1:8080",
            "[not-ipv6]:8080",
            "[::1]:8080:80",
            "[::1:8080",
            "https://proxy.synthetic.invalid:8080",
            "ftp://proxy.synthetic.invalid:8080",
            "user@proxy.synthetic.invalid:8080",
            "proxy.synthetic.invalid:8080/path",
        ] {
            let proxy = format!("https={address};http=fallback.synthetic.invalid:3128");
            assert_eq!(
                parse_winhttp_proxy_config(Some(&proxy), None).https_proxy,
                Some(("fallback.synthetic.invalid".into(), 3128)),
                "malformed HTTPS endpoint must use valid HTTP fallback"
            );
        }
        for address in ["socks.synthetic.invalid:0", "socks.synthetic.invalid:"] {
            let proxy = format!("socks={address}");
            assert!(
                parse_winhttp_proxy_config(Some(&proxy), None)
                    .socks_proxy
                    .is_none()
            );
        }
        assert_eq!(
            parse_winhttp_proxy_config(None, None),
            SystemProxySettings::default()
        );
    }

    #[test]
    fn windows_proxy_config_preserves_bypass_and_bounds_rule_count() {
        let settings = parse_winhttp_proxy_config(
            Some("proxy.synthetic.invalid:8080"),
            Some(" ; <local>;*.corp.synthetic.invalid [::1];127.*; "),
        );
        assert_eq!(
            settings.exceptions,
            vec!["<local>", "*.corp.synthetic.invalid", "[::1]", "127.*"]
        );
        for host in [
            "intranet",
            "api.corp.synthetic.invalid",
            "[::1]",
            "127.0.0.1",
        ] {
            assert!(should_bypass_proxy(host, &settings.exceptions, false));
        }
        assert!(!should_bypass_proxy(
            "api.synthetic.invalid",
            &settings.exceptions,
            false
        ));
        let bypass = std::iter::repeat_n("synthetic.invalid", 300)
            .collect::<Vec<_>>()
            .join(";");
        assert_eq!(
            parse_winhttp_proxy_config(None, Some(&bypass))
                .exceptions
                .len(),
            256
        );
    }
}
