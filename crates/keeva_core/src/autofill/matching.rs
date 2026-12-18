use crate::url::website_address;
use serde::Serialize;
use url::{Host, Url};

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd, Serialize)]
pub(crate) enum MatchLevel {
    #[serde(rename = "host")]
    Exact,
    #[serde(rename = "site")]
    Domain,
    #[serde(rename = "manual")]
    Manual,
}

/// A frame origin validated against its top-level origin.
pub(crate) struct Target {
    url: Url,
    /// Registrable domain of `url`, resolved once instead of per entry.
    site: Option<String>,
}

/// Pre-parsed HTTP(S) entry URL metadata cached once per snapshot.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct ParsedWebUrl {
    is_https: bool,
    host: Option<Host<String>>,
    port_sensitive: bool,
    port: Option<u16>,
    registrable: Option<String>,
}

impl ParsedWebUrl {
    pub(crate) fn parse(entry_url: &str) -> Option<Self> {
        let trimmed = entry_url.trim();
        if let Ok(entry) = website_address(trimmed) {
            return Some(Self {
                is_https: entry.scheme() == "https",
                host: entry.host().map(|h| h.to_owned()),
                port_sensitive: port_sensitive(&entry),
                port: entry.port_or_known_default(),
                registrable: registrable(&entry).map(str::to_owned),
            });
        }
        if trimmed.is_empty() || trimmed.contains("://") || trimmed.starts_with('/') {
            return None;
        }
        let authority = trimmed.split(['/', '?', '#']).next().unwrap_or("");
        if authority.is_empty()
            || authority.contains(['@', '\\'])
            || authority
                .chars()
                .any(|c| c.is_whitespace() || c.is_control())
        {
            return None;
        }
        let candidate = format!("https://{trimmed}");
        let entry = website_address(&candidate).ok()?;
        let valid_bare_host = match entry.host() {
            Some(Host::Domain(domain)) => {
                let host = domain.trim_end_matches('.');
                host == "localhost"
                    || host.ends_with(".localhost")
                    || (host.contains('.') && !host.starts_with('.') && !host.contains(".."))
            }
            Some(Host::Ipv4(_) | Host::Ipv6(_)) => true,
            None => false,
        };
        if !valid_bare_host {
            return None;
        }
        Some(Self {
            is_https: false,
            host: entry.host().map(|h| h.to_owned()),
            port_sensitive: port_sensitive(&entry),
            port: entry.port_or_known_default(),
            registrable: registrable(&entry).map(str::to_owned),
        })
    }

    pub(crate) fn is_https(&self) -> bool {
        self.is_https
    }
}

fn parse_origin(origin: &str) -> Option<Url> {
    let url = website_address(origin).ok()?;
    (url.origin().ascii_serialization() == origin).then_some(url)
}

fn port_sensitive(url: &Url) -> bool {
    match url.host() {
        Some(Host::Domain(domain)) => {
            let host = domain.trim_end_matches('.');
            host == "localhost" || host.ends_with(".localhost")
        }
        _ => true,
    }
}

fn registrable(url: &Url) -> Option<&str> {
    if port_sensitive(url) {
        return None;
    }
    psl::domain_str(url.domain()?)
}

fn same_site(a: &Url, b: &Url) -> bool {
    registrable(a).is_some_and(|site| registrable(b) == Some(site))
}

impl Target {
    pub(crate) fn new(top_origin: &str, frame_origin: &str) -> Option<Self> {
        let frame = parse_origin(frame_origin)?;
        if top_origin == frame_origin {
            return Some(Self::from_origin_url(frame));
        }
        let top = parse_origin(top_origin)?;
        same_site(&top, &frame).then(|| Self::from_origin_url(frame))
    }

    pub(crate) fn parse_single_origin(origin: &str) -> Option<Self> {
        parse_origin(origin).map(Self::from_origin_url)
    }

    pub(crate) fn from_origin_url(url: Url) -> Self {
        Self {
            site: registrable(&url).map(str::to_owned),
            url,
        }
    }

    pub(crate) fn origin_str(&self) -> String {
        self.url.origin().ascii_serialization()
    }

    pub(crate) fn classify_parsed(&self, entry: &ParsedWebUrl) -> Option<MatchLevel> {
        if entry.is_https && self.url.scheme() != "https" {
            return None;
        }
        let entry_host = entry.host.as_ref().map(|h| match h {
            Host::Domain(domain) => Host::Domain(domain.as_str()),
            Host::Ipv4(ip) => Host::Ipv4(*ip),
            Host::Ipv6(ip) => Host::Ipv6(*ip),
        });
        if entry_host == self.url.host() {
            if entry.port_sensitive && entry.port != self.url.port_or_known_default() {
                return Some(MatchLevel::Manual);
            }
            return Some(MatchLevel::Exact);
        }
        if self
            .site
            .as_deref()
            .is_some_and(|site| entry.registrable.as_deref() == Some(site))
        {
            return Some(MatchLevel::Domain);
        }
        Some(MatchLevel::Manual)
    }

    #[cfg(test)]
    pub(crate) fn classify(&self, entry_url: &str) -> Option<MatchLevel> {
        if entry_url.trim().is_empty() {
            return Some(MatchLevel::Manual);
        }
        let entry = ParsedWebUrl::parse(entry_url)?;
        self.classify_parsed(&entry)
    }
}

#[cfg(test)]
mod tests {
    use super::{MatchLevel::*, ParsedWebUrl, Target};
    use crate::url::website_address;

    #[test]
    fn matching_uses_registered_domains_including_private_suffixes() {
        let target =
            Target::new("https://www.example.co.uk", "https://auth.example.co.uk").unwrap();
        assert_eq!(
            target.classify("HTTPS://AUTH.example.co.uk/path"),
            Some(Exact)
        );
        assert_eq!(target.classify("https://example.co.uk/"), Some(Domain));
        assert_eq!(target.classify("https://other.co.uk"), Some(Manual));
        assert_eq!(target.classify("https://co.uk"), Some(Manual));
        assert!(Target::new("https://alice.github.io", "https://bob.github.io").is_none());
        assert!(Target::new("https://example.com", "https://example.com.invalid").is_none());
        assert!(Target::new("https://example.com", "https://example.com/path").is_none());
    }

    #[test]
    fn local_targets_are_port_bound_and_private_frames_require_same_origin() {
        for host in ["localhost", "test.localhost", "127.0.0.1", "[::1]"] {
            let origin = format!("http://{host}:8080");
            let target = Target::new(&origin, &origin).unwrap();
            let other = format!("http://{host}:8081");
            assert_eq!(target.classify(&origin), Some(Exact));
            assert_eq!(target.classify(&other), Some(Manual));
            assert!(Target::new(&origin, &other).is_none());
        }
    }

    #[test]
    fn manual_search_cannot_bypass_downgrade_or_malformed_url_checks() {
        let target = Target::new("http://example.com", "http://example.com").unwrap();
        assert_eq!(target.classify("https://example.com"), None);
        assert_eq!(target.classify("https://other.net"), None);
        assert_eq!(target.classify("https://me@example.com"), None);
        assert_eq!(target.classify(""), Some(Manual));
    }

    #[test]
    fn parsed_web_url_and_from_origin_url_match_target_classify_without_reparse() {
        let parsed_origin = website_address("https://auth.example.co.uk:443/login?next=1").unwrap();
        let target = Target::from_origin_url(parsed_origin);
        assert_eq!(target.origin_str(), "https://auth.example.co.uk");
        for raw in [
            "HTTPS://AUTH.example.co.uk/path",
            "https://example.co.uk/",
            "https://other.co.uk",
            "https://localhost:8080",
            "androidapp://com.example.app",
            "not-a-url",
        ] {
            let expected = target.classify(raw);
            let parsed_url = ParsedWebUrl::parse(raw);
            assert_eq!(
                parsed_url.as_ref().and_then(|u| target.classify_parsed(u)),
                expected,
                "parity mismatch for {raw}"
            );
        }
        let http_target = Target::new("http://example.com", "http://example.com").unwrap();
        let https_entry = ParsedWebUrl::parse("https://example.com/login").unwrap();
        assert!(https_entry.is_https());
        assert_eq!(http_target.classify_parsed(&https_entry), None);
    }

    #[test]
    fn bare_domains_parse_and_match_without_accepting_arbitrary_non_urls() {
        let target =
            Target::new("https://passport.baidu.com", "https://passport.baidu.com").unwrap();
        assert_eq!(target.classify("baidu.com"), Some(Domain));
        assert_eq!(target.classify("passport.baidu.com/v2/?login"), Some(Exact));
        assert_eq!(target.classify("not-a-url"), None);
        assert_eq!(target.classify("ftp://baidu.com"), None);
        assert_eq!(target.classify("me@baidu.com"), None);

        let http_target = Target::new("http://baidu.com", "http://baidu.com").unwrap();
        assert_eq!(http_target.classify("baidu.com"), Some(Exact));
        assert_eq!(http_target.classify("https://baidu.com"), None);
    }

    #[test]
    fn mixed_http_top_https_frame_target_preserves_existing_consumer_behavior() {
        let target = Target::new("http://example.com", "https://app.example.com").unwrap();
        assert_eq!(target.origin_str(), "https://app.example.com");
        assert_eq!(
            target.classify("https://app.example.com/login"),
            Some(Exact)
        );
        assert_eq!(target.classify("https://example.com/login"), Some(Domain));
        assert_eq!(target.classify("http://app.example.com/login"), Some(Exact));
    }
}
