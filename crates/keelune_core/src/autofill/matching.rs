use crate::url::website_address;
use serde::Serialize;
use url::{Host, Url};

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd, Serialize)]
pub(super) enum MatchLevel {
    #[serde(rename = "host")]
    Exact,
    #[serde(rename = "site")]
    Domain,
    #[serde(rename = "manual")]
    Manual,
}

/// A frame origin validated against its top-level origin.
pub(super) struct Target(Url);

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
    pub(super) fn new(top_origin: &str, frame_origin: &str) -> Option<Self> {
        let frame = parse_origin(frame_origin)?;
        let top = parse_origin(top_origin)?;
        (top == frame || same_site(&top, &frame)).then_some(Self(frame))
    }

    pub(super) fn classify(&self, entry_url: &str) -> Option<MatchLevel> {
        if entry_url.trim().is_empty() {
            return Some(MatchLevel::Manual);
        }
        let entry = website_address(entry_url).ok()?;
        if entry.scheme() == "https" && self.0.scheme() != "https" {
            return None;
        }
        if entry.host() == self.0.host() {
            if port_sensitive(&entry)
                && entry.port_or_known_default() != self.0.port_or_known_default()
            {
                return Some(MatchLevel::Manual);
            }
            return Some(MatchLevel::Exact);
        }
        if same_site(&entry, &self.0) {
            return Some(MatchLevel::Domain);
        }
        Some(MatchLevel::Manual)
    }
}

#[cfg(test)]
mod tests {
    use super::{MatchLevel::*, Target};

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
}
