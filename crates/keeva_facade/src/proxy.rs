//! Operating-system proxy discovery for the shared Rust HTTPS adapter.
//! Proxy addresses are transport metadata only and must never be logged or persisted.

use std::net::IpAddr;

#[cfg(any(target_os = "linux", test))]
mod linux;
#[cfg(any(target_os = "windows", test))]
mod windows;

use ureq::{Proxy, ProxyProtocol};

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub(crate) struct SystemProxySettings {
    pub https_proxy: Option<(String, u16)>,
    pub socks_proxy: Option<(String, u16)>,
    pub exceptions: Vec<String>,
    pub exclude_simple_hostnames: bool,
}

pub(crate) fn resolve_system_proxy(url: &str) -> Option<Proxy> {
    let settings = read_system_proxy_settings()?;
    select_proxy_for_url(url, &settings)
}

pub(crate) fn select_proxy_for_url(url: &str, settings: &SystemProxySettings) -> Option<Proxy> {
    let uri: ureq::http::Uri = url.parse().ok()?;
    let host = uri.host()?;
    if should_bypass_proxy(
        host,
        &settings.exceptions,
        settings.exclude_simple_hostnames,
    ) {
        return None;
    }
    if let Some((proxy_host, port)) = settings.https_proxy.as_ref()
        && let Some(proxy) = build_proxy(ProxyProtocol::Http, proxy_host, *port)
    {
        return Some(proxy);
    }
    if let Some((proxy_host, port)) = settings.socks_proxy.as_ref()
        && let Some(proxy) = build_proxy(ProxyProtocol::Socks5h, proxy_host, *port)
    {
        return Some(proxy);
    }
    None
}

fn build_proxy(protocol: ProxyProtocol, host: &str, port: u16) -> Option<Proxy> {
    let host = host.trim();
    if host.is_empty() || port == 0 {
        return None;
    }
    let ipv6_authority;
    let host = if host.parse::<std::net::Ipv6Addr>().is_ok() {
        ipv6_authority = format!("[{host}]");
        &ipv6_authority
    } else {
        host
    };
    Proxy::builder(protocol).host(host).port(port).build().ok()
}

pub(crate) fn should_bypass_proxy(
    raw_host: &str,
    exceptions: &[String],
    exclude_simple_hostnames: bool,
) -> bool {
    let host = normalize_host(raw_host);
    if host.is_empty() {
        return false;
    }
    if exclude_simple_hostnames && is_simple_hostname(&host) {
        return true;
    }
    exceptions
        .iter()
        .any(|pattern| matches_exception(&host, pattern))
}

fn normalize_host(raw: &str) -> String {
    let trimmed = raw.trim();
    let unbracketed = trimmed
        .strip_prefix('[')
        .and_then(|s| s.strip_suffix(']'))
        .unwrap_or(trimmed);
    unbracketed.trim_end_matches('.').to_ascii_lowercase()
}

fn is_simple_hostname(host: &str) -> bool {
    !host.contains('.') && host.parse::<IpAddr>().is_err()
}

fn matches_exception(host: &str, raw_pattern: &str) -> bool {
    let pattern = raw_pattern.trim();
    if pattern.is_empty() {
        return false;
    }
    if pattern == "*" {
        return true;
    }
    if pattern.eq_ignore_ascii_case("<local>") {
        return is_simple_hostname(host);
    }
    if let Some((net, prefix)) = pattern.split_once('/') {
        return matches_cidr(host, net, prefix);
    }
    if pattern.starts_with("*.") || pattern.starts_with('.') {
        let suffix = normalize_host(pattern.trim_start_matches('*').trim_start_matches('.'));
        if suffix.is_empty() || host.len() <= suffix.len() {
            return false;
        }
        return host.ends_with(&suffix) && host.as_bytes()[host.len() - suffix.len() - 1] == b'.';
    }
    if pattern.ends_with('*') || pattern.ends_with('.') {
        let prefix = pattern.trim_end_matches('*').to_ascii_lowercase();
        return !prefix.is_empty() && host.starts_with(&prefix);
    }
    host == normalize_host(pattern)
}

fn matches_cidr(host: &str, raw_net: &str, raw_prefix: &str) -> bool {
    let Ok(host_ip) = host.parse::<IpAddr>() else {
        return false;
    };
    let Ok(net_ip) = normalize_host(raw_net).parse::<IpAddr>() else {
        return false;
    };
    let Ok(prefix) = raw_prefix.trim().parse::<u32>() else {
        return false;
    };
    match (host_ip, net_ip) {
        (IpAddr::V4(h), IpAddr::V4(n)) if prefix <= 32 => {
            let mask = if prefix == 0 {
                0
            } else {
                u32::MAX << (32 - prefix)
            };
            (u32::from(h) & mask) == (u32::from(n) & mask)
        }
        (IpAddr::V6(h), IpAddr::V6(n)) if prefix <= 128 => {
            let mask = if prefix == 0 {
                0
            } else {
                u128::MAX << (128 - prefix)
            };
            (u128::from(h) & mask) == (u128::from(n) & mask)
        }
        _ => false,
    }
}

#[cfg(any(target_os = "android", test))]
fn parse_java_proxy_properties(properties: &[Option<String>; 7]) -> SystemProxySettings {
    let pair = |host_index: usize, port_index: usize, default_port: Option<u16>| {
        let host = properties[host_index].as_deref()?.trim();
        if host.is_empty() {
            return None;
        }
        let port = match properties[port_index].as_deref().map(str::trim) {
            None | Some("") => default_port?,
            Some(raw) => raw.parse::<u16>().ok().filter(|port| *port > 0)?,
        };
        Some((host.to_owned(), port))
    };
    SystemProxySettings {
        https_proxy: pair(0, 1, None).or_else(|| pair(2, 3, None)),
        socks_proxy: pair(4, 5, Some(1080)),
        exceptions: properties[6]
            .as_deref()
            .unwrap_or("")
            .split('|')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .collect(),
        exclude_simple_hostnames: false,
    }
}

#[cfg(target_os = "macos")]
fn read_system_proxy_settings() -> Option<SystemProxySettings> {
    macos::read_system_proxy_settings()
}

#[cfg(target_os = "android")]
fn read_system_proxy_settings() -> Option<SystemProxySettings> {
    android::read_system_proxy_settings()
}

#[cfg(target_os = "linux")]
fn read_system_proxy_settings() -> Option<SystemProxySettings> {
    linux::read_system_proxy_settings()
}

#[cfg(target_os = "windows")]
fn read_system_proxy_settings() -> Option<SystemProxySettings> {
    windows::read_system_proxy_settings()
}

#[cfg(not(any(
    target_os = "macos",
    target_os = "android",
    target_os = "windows",
    target_os = "linux"
)))]
fn read_system_proxy_settings() -> Option<SystemProxySettings> {
    None
}

#[cfg(target_os = "android")]
mod android {
    use super::{SystemProxySettings, parse_java_proxy_properties};
    use jni::{
        jni_sig, jni_str,
        objects::{JString, JValue},
    };

    fn property(env: &mut jni::Env<'_>, key: &str) -> jni::errors::Result<Option<String>> {
        let key = JString::from_str(env, key)?;
        let value = env
            .call_static_method(
                jni_str!("java/lang/System"),
                jni_str!("getProperty"),
                jni_sig!("(Ljava/lang/String;)Ljava/lang/String;"),
                &[JValue::Object(key.as_ref())],
            )?
            .l()?;
        if value.is_null() {
            return Ok(None);
        }
        env.cast_local::<JString>(value)?
            .try_to_string(env)
            .map(Some)
    }

    pub(super) fn read_system_proxy_settings() -> Option<SystemProxySettings> {
        let vm = crate::android_tls::java_vm()?;
        vm.attach_current_thread(|env| -> jni::errors::Result<SystemProxySettings> {
            let properties = [
                property(env, "https.proxyHost")?,
                property(env, "https.proxyPort")?,
                property(env, "http.proxyHost")?,
                property(env, "http.proxyPort")?,
                property(env, "socksProxyHost")?,
                property(env, "socksProxyPort")?,
                property(env, "http.nonProxyHosts")?,
            ];
            Ok(parse_java_proxy_properties(&properties))
        })
        .ok()
    }
}

#[cfg(target_os = "macos")]
mod macos {
    use std::ffi::{CStr, c_char, c_void};

    use super::SystemProxySettings;

    type CFTypeRef = *const c_void;
    type CFDictionaryRef = *const c_void;
    type CFStringRef = *const c_void;
    type CFNumberRef = *const c_void;
    type CFArrayRef = *const c_void;
    type CFTypeID = usize;
    type CFIndex = isize;

    const K_CF_STRING_ENCODING_UTF8: u32 = 0x0800_0100;
    const K_CF_NUMBER_SINT32_TYPE: CFIndex = 3;
    const MAX_PROXY_STRING_BYTES: usize = 4096;
    const MAX_EXCEPTIONS: usize = 256;

    #[link(name = "CFNetwork", kind = "framework")]
    unsafe extern "C" {
        fn CFNetworkCopySystemProxySettings() -> CFDictionaryRef;
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn CFRelease(cf: CFTypeRef);
        fn CFGetTypeID(cf: CFTypeRef) -> CFTypeID;
        fn CFDictionaryGetTypeID() -> CFTypeID;
        fn CFDictionaryGetValue(the_dict: CFDictionaryRef, key: *const c_void) -> *const c_void;
        fn CFStringGetTypeID() -> CFTypeID;
        fn CFStringCreateWithBytes(
            alloc: *const c_void,
            bytes: *const u8,
            num_bytes: CFIndex,
            encoding: u32,
            is_external_representation: u8,
        ) -> CFStringRef;
        fn CFStringGetLength(the_string: CFStringRef) -> CFIndex;
        fn CFStringGetMaximumSizeForEncoding(length: CFIndex, encoding: u32) -> CFIndex;
        fn CFStringGetCString(
            the_string: CFStringRef,
            buffer: *mut c_char,
            buffer_size: CFIndex,
            encoding: u32,
        ) -> u8;
        fn CFNumberGetTypeID() -> CFTypeID;
        fn CFNumberGetValue(number: CFNumberRef, the_type: CFIndex, value_ptr: *mut c_void) -> u8;
        fn CFArrayGetTypeID() -> CFTypeID;
        fn CFArrayGetCount(the_array: CFArrayRef) -> CFIndex;
        fn CFArrayGetValueAtIndex(the_array: CFArrayRef, idx: CFIndex) -> *const c_void;
    }

    struct OwnedCf(CFTypeRef);

    impl Drop for OwnedCf {
        fn drop(&mut self) {
            if !self.0.is_null() {
                // SAFETY: `self.0` was returned by a CoreFoundation/CFNetwork Copy/Create rule.
                unsafe { CFRelease(self.0) };
            }
        }
    }

    fn cf_string(text: &str) -> Option<OwnedCf> {
        let len = CFIndex::try_from(text.len()).ok()?;
        // SAFETY: `text.as_ptr()` is valid for `len` UTF-8 bytes during the call.
        let ptr = unsafe {
            CFStringCreateWithBytes(
                std::ptr::null(),
                text.as_ptr(),
                len,
                K_CF_STRING_ENCODING_UTF8,
                0,
            )
        };
        if ptr.is_null() {
            None
        } else {
            Some(OwnedCf(ptr))
        }
    }

    fn dict_value(dict: CFDictionaryRef, key: &str) -> Option<CFTypeRef> {
        let cf_key = cf_string(key)?;
        // SAFETY: `dict` is verified as a CFDictionary and `cf_key.0` is a valid CFString.
        let val = unsafe { CFDictionaryGetValue(dict, cf_key.0) };
        if val.is_null() { None } else { Some(val) }
    }

    fn dict_i32(dict: CFDictionaryRef, key: &str) -> Option<i32> {
        let val = dict_value(dict, key)?;
        // SAFETY: `val` is non-null; we check its CFTypeID before calling CFNumberGetValue.
        unsafe {
            if CFGetTypeID(val) != CFNumberGetTypeID() {
                return None;
            }
            let mut out: i32 = 0;
            let ok = CFNumberGetValue(
                val,
                K_CF_NUMBER_SINT32_TYPE,
                std::ptr::addr_of_mut!(out).cast::<c_void>(),
            );
            (ok != 0).then_some(out)
        }
    }

    fn read_cf_string(val: CFTypeRef) -> Option<String> {
        if val.is_null() {
            return None;
        }
        // SAFETY: `val` is non-null; we verify CFStringGetTypeID before reading into a bounded buffer.
        unsafe {
            if CFGetTypeID(val) != CFStringGetTypeID() {
                return None;
            }
            let len = CFStringGetLength(val);
            if len <= 0 {
                return None;
            }
            let max_bytes = CFStringGetMaximumSizeForEncoding(len, K_CF_STRING_ENCODING_UTF8);
            let buf_len = usize::try_from(max_bytes).ok()?.checked_add(1)?;
            if buf_len > MAX_PROXY_STRING_BYTES {
                return None;
            }
            let mut buf = vec![0u8; buf_len];
            let ok = CFStringGetCString(
                val,
                buf.as_mut_ptr().cast::<c_char>(),
                CFIndex::try_from(buf.len()).ok()?,
                K_CF_STRING_ENCODING_UTF8,
            );
            if ok == 0 {
                return None;
            }
            let cstr = CStr::from_bytes_until_nul(&buf).ok()?;
            Some(cstr.to_str().ok()?.to_owned())
        }
    }

    fn dict_string(dict: CFDictionaryRef, key: &str) -> Option<String> {
        read_cf_string(dict_value(dict, key)?)
    }

    fn dict_string_list(dict: CFDictionaryRef, key: &str) -> Vec<String> {
        let Some(val) = dict_value(dict, key) else {
            return Vec::new();
        };
        // SAFETY: `val` is non-null; we check CFArrayGetTypeID and bound index within `0..count`.
        unsafe {
            if CFGetTypeID(val) != CFArrayGetTypeID() {
                return Vec::new();
            }
            let count = CFArrayGetCount(val);
            if count <= 0 {
                return Vec::new();
            }
            let limit = usize::try_from(count).unwrap_or(0).min(MAX_EXCEPTIONS);
            let mut out = Vec::with_capacity(limit);
            for i in 0..limit {
                let item = CFArrayGetValueAtIndex(val, i as CFIndex);
                if let Some(text) = read_cf_string(item) {
                    out.push(text);
                }
            }
            out
        }
    }

    fn read_proxy_pair(
        dict: CFDictionaryRef,
        enable_key: &str,
        host_key: &str,
        port_key: &str,
    ) -> Option<(String, u16)> {
        if dict_i32(dict, enable_key).unwrap_or(0) == 0 {
            return None;
        }
        let host = dict_string(dict, host_key)?;
        let port = u16::try_from(dict_i32(dict, port_key)?).ok()?;
        (port > 0 && !host.trim().is_empty()).then_some((host, port))
    }

    pub(super) fn read_system_proxy_settings() -> Option<SystemProxySettings> {
        // SAFETY: CFNetworkCopySystemProxySettings takes no arguments and returns an owned CFDictionary or NULL.
        let raw = unsafe { CFNetworkCopySystemProxySettings() };
        if raw.is_null() {
            return None;
        }
        let dict = OwnedCf(raw);
        // SAFETY: `dict.0` is non-null; verify CFDictionaryGetTypeID before querying keys.
        if unsafe { CFGetTypeID(dict.0) != CFDictionaryGetTypeID() } {
            return None;
        }
        Some(SystemProxySettings {
            https_proxy: read_proxy_pair(dict.0, "HTTPSEnable", "HTTPSProxy", "HTTPSPort"),
            socks_proxy: read_proxy_pair(dict.0, "SOCKSEnable", "SOCKSProxy", "SOCKSPort"),
            exceptions: dict_string_list(dict.0, "ExceptionsList"),
            exclude_simple_hostnames: dict_i32(dict.0, "ExcludeSimpleHostnames").unwrap_or(0) != 0,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prefers_https_proxy_over_socks_and_falls_back_to_socks5h() {
        let both = SystemProxySettings {
            https_proxy: Some(("127.0.0.1".into(), 7897)),
            socks_proxy: Some(("127.0.0.1".into(), 7898)),
            exceptions: vec!["localhost".into(), "127.0.0.1".into()],
            exclude_simple_hostnames: false,
        };
        let selected = select_proxy_for_url("https://api.dropboxapi.com/oauth2/token", &both)
            .expect("expected HTTPS CONNECT proxy");
        assert_eq!(selected.protocol(), ProxyProtocol::Http);
        assert_eq!(selected.host(), "127.0.0.1");
        assert_eq!(selected.port(), 7897);

        let socks_only = SystemProxySettings {
            https_proxy: None,
            socks_proxy: Some(("127.0.0.1".into(), 7898)),
            exceptions: vec![],
            exclude_simple_hostnames: false,
        };
        let selected_socks =
            select_proxy_for_url("https://api.dropboxapi.com/oauth2/token", &socks_only)
                .expect("expected SOCKS5h proxy");
        assert_eq!(selected_socks.protocol(), ProxyProtocol::Socks5h);
        assert_eq!(selected_socks.port(), 7898);
        assert!(
            !selected_socks.resolve_target(),
            "SOCKS5h must delegate DNS resolution to the proxy"
        );
    }

    #[test]
    fn bypasses_exact_wildcard_local_and_cidr_exceptions() {
        let exceptions: Vec<String> = [
            "127.0.0.1",
            "localhost",
            "*.local",
            ".corp.internal",
            "192.168.0.0/16",
            "10.0.0.0/8",
            "172.16.0.0/12",
            "fe80::/10",
            "<local>",
        ]
        .into_iter()
        .map(str::to_owned)
        .collect();

        for bypassed in [
            "127.0.0.1",
            "LOCALHOST",
            "nas.local",
            "webdav.corp.internal",
            "192.168.1.42",
            "10.20.30.40",
            "172.20.1.5",
            "[fe80::1]",
            "intranet",
        ] {
            assert!(
                should_bypass_proxy(bypassed, &exceptions, false),
                "expected {bypassed} to bypass proxy"
            );
        }

        for proxied in [
            "api.dropboxapi.com",
            "local.example",
            "notlocal.test",
            "corp.internal",
            "172.32.0.1",
            "192.169.0.1",
            "8.8.8.8",
        ] {
            assert!(
                !should_bypass_proxy(proxied, &exceptions, false),
                "expected {proxied} to use proxy"
            );
        }
    }

    #[test]
    fn android_java_properties_prefer_https_and_preserve_exclusions() {
        let properties = [
            Some("proxy.synthetic.invalid".into()),
            Some("8080".into()),
            Some("fallback.synthetic.invalid".into()),
            Some("3128".into()),
            Some("socks.synthetic.invalid".into()),
            None,
            Some(" localhost |127.*|[::1]| ".into()),
        ];
        let settings = parse_java_proxy_properties(&properties);
        assert_eq!(
            settings.https_proxy,
            Some(("proxy.synthetic.invalid".into(), 8080))
        );
        assert_eq!(
            settings.socks_proxy,
            Some(("socks.synthetic.invalid".into(), 1080))
        );
        assert!(should_bypass_proxy(
            "127.0.0.1",
            &settings.exceptions,
            false
        ));
        assert!(should_bypass_proxy("[::1]", &settings.exceptions, false));
        assert!(!should_bypass_proxy(
            "api.synthetic.invalid",
            &settings.exceptions,
            false
        ));
    }

    #[test]
    fn android_java_properties_use_http_fallback_and_reject_invalid_ports() {
        let mut properties = [
            None,
            None,
            Some("wifi.synthetic.invalid".into()),
            Some("8080".into()),
            None,
            None,
            None,
        ];
        assert_eq!(
            parse_java_proxy_properties(&properties).https_proxy,
            Some(("wifi.synthetic.invalid".into(), 8080))
        );
        properties[0] = Some("https.synthetic.invalid".into());
        properties[1] = Some("65536".into());
        assert_eq!(
            parse_java_proxy_properties(&properties).https_proxy,
            Some(("wifi.synthetic.invalid".into(), 8080))
        );
        properties[3] = Some("0".into());
        properties[4] = Some("socks.synthetic.invalid".into());
        properties[5] = Some("-1".into());
        let settings = parse_java_proxy_properties(&properties);
        assert!(settings.https_proxy.is_none());
        assert!(settings.socks_proxy.is_none());
    }

    #[test]
    fn select_proxy_returns_none_for_bypassed_local_webdav_url() {
        let settings = SystemProxySettings {
            https_proxy: Some(("127.0.0.1".into(), 7897)),
            socks_proxy: None,
            exceptions: vec!["192.168.0.0/16".into(), "*.local".into()],
            exclude_simple_hostnames: true,
        };
        assert!(select_proxy_for_url("https://192.168.1.10/dav/", &settings).is_none());
        assert!(select_proxy_for_url("https://nas.local/dav/", &settings).is_none());
        assert!(select_proxy_for_url("https://nas/dav/", &settings).is_none());
        assert!(
            select_proxy_for_url("https://api.dropboxapi.com/oauth2/token", &settings).is_some()
        );
    }
}
