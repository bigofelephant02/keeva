use crate::autofill::matching::Target;
use crate::url::website_address;

use super::{SystemCallingOrigin, SystemFillTarget};

const MAX_LABEL_CHARS: usize = 128;

pub const OWN_ANDROID_PACKAGE: &str = "tech.taicheng.keelune";

/// Android browser packages trusted to supply authentic web domains for auto-matching.
pub(super) const TRUSTED_ANDROID_BROWSERS: &[&str] = &[
    "com.android.chrome",
    "com.chrome.beta",
    "com.chrome.dev",
    "com.chrome.canary",
    "org.mozilla.firefox",
    "org.mozilla.firefox_beta",
    "org.mozilla.fenix",
    "org.mozilla.focus",
    "com.microsoft.emmx",
    "com.microsoft.emmx.beta",
    "com.microsoft.emmx.canary",
    "com.microsoft.emmx.dev",
    "com.brave.browser",
    "com.brave.browser_beta",
    "com.brave.browser_nightly",
    "com.sec.android.app.sbrowser",
    "com.sec.android.app.sbrowser.beta",
    "com.vivaldi.browser",
    "com.opera.browser",
    "com.opera.mini.native",
    "com.duckduckgo.mobile.android",
    "org.cromite.cromite",
    "app.vanadium.browser",
];

/// Official Google Password Manager privileged Android browser allowlist (`apps.json`),
/// filtered to `TRUSTED_ANDROID_BROWSERS` and `"build": "release"` signatures only.
/// `org.cromite.cromite` remains trusted for package-name AutofillService matching,
/// but has no official entry in Google's GPM allowlist and is intentionally omitted.
pub const PRIVILEGED_ANDROID_BROWSERS_JSON: &str = r#"{"apps":[{"type":"android","info":{"package_name":"com.android.chrome","signatures":[{"build":"release","cert_fingerprint_sha256":"F0:FD:6C:5B:41:0F:25:CB:25:C3:B5:33:46:C8:97:2F:AE:30:F8:EE:74:11:DF:91:04:80:AD:6B:2D:60:DB:83"}]}},{"type":"android","info":{"package_name":"com.chrome.beta","signatures":[{"build":"release","cert_fingerprint_sha256":"DA:63:3D:34:B6:9E:63:AE:21:03:B4:9D:53:CE:05:2F:C5:F7:F3:C5:3A:AB:94:FD:C2:A2:08:BD:FD:14:24:9C"},{"build":"release","cert_fingerprint_sha256":"3D:7A:12:23:01:9A:A3:9D:9E:A0:E3:43:6A:B7:C0:89:6B:FB:4F:B6:79:F4:DE:5F:E7:C2:3F:32:6C:8F:99:4A"}]}},{"type":"android","info":{"package_name":"com.chrome.dev","signatures":[{"build":"release","cert_fingerprint_sha256":"90:44:EE:5F:EE:4B:BC:5E:21:DD:44:66:54:31:C4:EB:1F:1F:71:A3:27:16:A0:BC:92:7B:CB:B3:92:33:CA:BF"},{"build":"release","cert_fingerprint_sha256":"3D:7A:12:23:01:9A:A3:9D:9E:A0:E3:43:6A:B7:C0:89:6B:FB:4F:B6:79:F4:DE:5F:E7:C2:3F:32:6C:8F:99:4A"}]}},{"type":"android","info":{"package_name":"com.chrome.canary","signatures":[{"build":"release","cert_fingerprint_sha256":"20:19:DF:A1:FB:23:EF:BF:70:C5:BC:D1:44:3C:5B:EA:B0:4F:3F:2F:F4:36:6E:9A:C1:E3:45:76:39:A2:4C:FC"}]}},{"type":"android","info":{"package_name":"org.mozilla.firefox","signatures":[{"build":"release","cert_fingerprint_sha256":"A7:8B:62:A5:16:5B:44:94:B2:FE:AD:9E:76:A2:80:D2:2D:93:7F:EE:62:51:AE:CE:59:94:46:B2:EA:31:9B:04"}]}},{"type":"android","info":{"package_name":"org.mozilla.firefox_beta","signatures":[{"build":"release","cert_fingerprint_sha256":"A7:8B:62:A5:16:5B:44:94:B2:FE:AD:9E:76:A2:80:D2:2D:93:7F:EE:62:51:AE:CE:59:94:46:B2:EA:31:9B:04"}]}},{"type":"android","info":{"package_name":"org.mozilla.fenix","signatures":[{"build":"release","cert_fingerprint_sha256":"50:04:77:90:88:E7:F9:88:D5:BC:5C:C5:F8:79:8F:EB:F4:F8:CD:08:4A:1B:2A:46:EF:D4:C8:EE:4A:EA:F2:11"}]}},{"type":"android","info":{"package_name":"org.mozilla.focus","signatures":[{"build":"release","cert_fingerprint_sha256":"62:03:A4:73:BE:36:D6:4E:E3:7F:87:FA:50:0E:DB:C7:9E:AB:93:06:10:AB:9B:9F:A4:CA:7D:5C:1F:1B:4F:FC"}]}},{"type":"android","info":{"package_name":"com.microsoft.emmx","signatures":[{"build":"release","cert_fingerprint_sha256":"01:E1:99:97:10:A8:2C:27:49:B4:D5:0C:44:5D:C8:5D:67:0B:61:36:08:9D:0A:76:6A:73:82:7C:82:A1:EA:C9"}]}},{"type":"android","info":{"package_name":"com.microsoft.emmx.beta","signatures":[{"build":"release","cert_fingerprint_sha256":"01:E1:99:97:10:A8:2C:27:49:B4:D5:0C:44:5D:C8:5D:67:0B:61:36:08:9D:0A:76:6A:73:82:7C:82:A1:EA:C9"}]}},{"type":"android","info":{"package_name":"com.microsoft.emmx.canary","signatures":[{"build":"release","cert_fingerprint_sha256":"01:E1:99:97:10:A8:2C:27:49:B4:D5:0C:44:5D:C8:5D:67:0B:61:36:08:9D:0A:76:6A:73:82:7C:82:A1:EA:C9"}]}},{"type":"android","info":{"package_name":"com.microsoft.emmx.dev","signatures":[{"build":"release","cert_fingerprint_sha256":"01:E1:99:97:10:A8:2C:27:49:B4:D5:0C:44:5D:C8:5D:67:0B:61:36:08:9D:0A:76:6A:73:82:7C:82:A1:EA:C9"}]}},{"type":"android","info":{"package_name":"com.brave.browser","signatures":[{"build":"release","cert_fingerprint_sha256":"9C:2D:B7:05:13:51:5F:DB:FB:BC:58:5B:3E:DF:3D:71:23:D4:DC:67:C9:4F:FD:30:63:61:C1:D7:9B:BF:18:AC"}]}},{"type":"android","info":{"package_name":"com.brave.browser_beta","signatures":[{"build":"release","cert_fingerprint_sha256":"9C:2D:B7:05:13:51:5F:DB:FB:BC:58:5B:3E:DF:3D:71:23:D4:DC:67:C9:4F:FD:30:63:61:C1:D7:9B:BF:18:AC"}]}},{"type":"android","info":{"package_name":"com.brave.browser_nightly","signatures":[{"build":"release","cert_fingerprint_sha256":"9C:2D:B7:05:13:51:5F:DB:FB:BC:58:5B:3E:DF:3D:71:23:D4:DC:67:C9:4F:FD:30:63:61:C1:D7:9B:BF:18:AC"}]}},{"type":"android","info":{"package_name":"com.sec.android.app.sbrowser","signatures":[{"build":"release","cert_fingerprint_sha256":"34:DF:0E:7A:9F:1C:F1:89:2E:45:C0:56:B4:97:3C:D8:1C:CF:14:8A:40:50:D1:1A:EA:4A:C5:A6:5F:90:0A:42"}]}},{"type":"android","info":{"package_name":"com.sec.android.app.sbrowser.beta","signatures":[{"build":"release","cert_fingerprint_sha256":"34:DF:0E:7A:9F:1C:F1:89:2E:45:C0:56:B4:97:3C:D8:1C:CF:14:8A:40:50:D1:1A:EA:4A:C5:A6:5F:90:0A:42"}]}},{"type":"android","info":{"package_name":"com.vivaldi.browser","signatures":[{"build":"release","cert_fingerprint_sha256":"E8:A7:85:44:65:5B:A8:C0:98:17:F7:32:76:8F:56:89:B1:66:2E:C4:B2:BC:5A:0B:C0:EC:13:8D:33:CA:3D:1E"}]}},{"type":"android","info":{"package_name":"com.opera.browser","signatures":[{"build":"release","cert_fingerprint_sha256":"5D:6A:FB:F8:7F:65:2A:F0:46:47:AD:A0:DF:63:4C:F2:23:70:90:0B:16:4B:09:D5:0B:D2:3A:A2:CB:52:85:B8"}]}},{"type":"android","info":{"package_name":"com.opera.mini.native","signatures":[{"build":"release","cert_fingerprint_sha256":"57:AC:BC:52:5F:1B:2E:BD:19:19:6C:D6:F0:14:39:7C:C9:10:FD:18:84:1E:0A:E8:50:FE:BC:3E:1E:59:3F:F2"}]}},{"type":"android","info":{"package_name":"com.duckduckgo.mobile.android","signatures":[{"build":"release","cert_fingerprint_sha256":"BB:7B:B3:1C:57:3C:46:A1:DA:7F:C5:C5:28:A6:AC:F4:32:10:84:56:FE:EC:50:81:0C:7F:33:69:4E:B3:D2:D4"}]}},{"type":"android","info":{"package_name":"app.vanadium.browser","signatures":[{"build":"release","cert_fingerprint_sha256":"C6:AD:B8:B8:3C:6D:4C:17:D2:92:AF:DE:56:FD:48:8A:51:D3:16:FF:8F:2C:11:C5:41:02:23:BF:F8:A7:DB:B3"}]}}]}"#;

pub const fn privileged_android_browsers_json() -> &'static str {
    PRIVILEGED_ANDROID_BROWSERS_JSON
}

/// Parse and canonicalize an OS-reported HTTP(S) calling origin without path/query/fragment.
pub fn parse_calling_origin(raw_origin: &str) -> Option<SystemCallingOrigin> {
    let trimmed = raw_origin.trim();
    if trimmed.is_empty() || trimmed.ends_with('?') || trimmed.ends_with('#') {
        return None;
    }
    let parsed = website_address(trimmed).ok()?;
    if parsed.path() != "/" || parsed.query().is_some() || parsed.fragment().is_some() {
        return None;
    }
    let origin = parsed.origin().ascii_serialization();
    let web_scheme = parsed.scheme().to_owned();
    let web_domain = origin.strip_prefix(&format!("{web_scheme}://"))?.to_owned();
    let _ = Target::from_origin_url(parsed);
    Some(SystemCallingOrigin {
        origin,
        web_domain,
        web_scheme,
    })
}

pub(super) fn resolve_target_components(
    target: &SystemFillTarget,
) -> (Option<String>, Option<Target>, String) {
    if is_own_android_package(target.app_id.as_deref()) {
        return (None, None, String::new());
    }
    let app_id = sanitize_package_name(target.app_id.as_deref());
    let trusted_web = parse_trusted_web_target(target, app_id.as_deref());
    let target_label = trusted_web
        .as_ref()
        .map(Target::origin_str)
        .or_else(|| app_id.clone())
        .unwrap_or_default();
    (app_id, trusted_web, target_label)
}

/// Authoritative Rust-computed target label (verified origin or sanitized app ID; empty for self).
pub fn resolve_target_label(target: &SystemFillTarget) -> String {
    resolve_target_components(target).2
}

pub(crate) fn is_trusted_android_browser(package_name: &str) -> bool {
    TRUSTED_ANDROID_BROWSERS.contains(&package_name)
}

pub(super) fn is_own_android_package(app_id: Option<&str>) -> bool {
    app_id.is_some_and(|id| id.trim() == OWN_ANDROID_PACKAGE)
}

pub(super) fn sanitize_package_name(raw: Option<&str>) -> Option<String> {
    let trimmed = raw?.trim();
    if trimmed.is_empty()
        || trimmed.len() > MAX_LABEL_CHARS
        || trimmed.chars().any(|c| c.is_control() || c.is_whitespace())
        || trimmed.contains("..")
        || trimmed.contains('/')
        || trimmed.contains('\\')
    {
        return None;
    }
    Some(trimmed.to_owned())
}

fn parse_trusted_web_target(target: &SystemFillTarget, app_id: Option<&str>) -> Option<Target> {
    let trusted =
        target.web_origin_verified_by_os || app_id.is_some_and(is_trusted_android_browser);
    if !trusted {
        return None;
    }
    let raw_domain = target.web_domain.as_deref()?.trim();
    if raw_domain.is_empty() || raw_domain.chars().any(char::is_control) {
        return None;
    }
    let candidate = if let Some((scheme, _)) = raw_domain.split_once("://") {
        if let Some(expected) = target
            .web_scheme
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            && !scheme.eq_ignore_ascii_case(expected)
        {
            return None;
        }
        raw_domain.to_owned()
    } else {
        let scheme = match target.web_scheme.as_deref().map(str::trim) {
            None | Some("") => "https",
            Some(s) if s.eq_ignore_ascii_case("https") => "https",
            Some(s) if s.eq_ignore_ascii_case("http") => "http",
            Some(_) => return None,
        };
        format!("{scheme}://{raw_domain}")
    };
    let parsed = website_address(&candidate).ok()?;
    Some(Target::from_origin_url(parsed))
}
