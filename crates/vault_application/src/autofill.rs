//! Website fill policy. Browser and OS transports only supply target evidence.
use crate::{CoreHost, SessionToken, allocate_handle};
use std::time::{Duration, Instant};
use url::{Origin, Url};
use vault_domain::{CoreError, MAX_PAGE_SIZE};
use zeroize::Zeroizing;

const LIFETIME: Duration = Duration::from_secs(30);
const MAX_SCAN: u64 = 10_000;
const MAX_CANDIDATES: usize = 16;

fn https_origin(value: &str) -> Option<Origin> {
    let authority = value
        .strip_prefix("https://")?
        .split(['/', '?', '#'])
        .next()?;
    if value.len() > 8192
        || authority.is_empty()
        || authority.contains('@')
        || value
            .chars()
            .any(|c| c.is_control() || c.is_whitespace() || c == '\\')
    {
        return None;
    }
    let url = Url::parse(value).ok()?;
    if url.host().is_none() || !url.username().is_empty() || url.password().is_some() {
        return None;
    }
    Some(url.origin())
}

#[derive(serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LoginField {
    name: String,
    autocomplete: String,
    empty: bool,
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct LoginForm {
    action_origin: String,
    has_action_override: bool,
    identifiers: Vec<LoginField>,
    passwords: Vec<LoginField>,
}

#[derive(Clone, Copy, PartialEq, Eq, serde::Serialize)]
pub struct LoginTarget {
    form: usize,
    identifier: usize,
}

fn select_login_target(origin: &str, forms: &[LoginForm]) -> Option<LoginTarget> {
    let mut matched = None;
    for (form, candidate) in forms.iter().enumerate() {
        if candidate.action_origin != origin || candidate.has_action_override { continue; }
        let [password] = candidate.passwords.as_slice() else { continue };
        let mut declared = candidate.identifiers.iter().enumerate()
            .filter(|(_, field)| field.autocomplete.eq_ignore_ascii_case("username"));
        let first = declared.next();
        let unmarked = |field: &LoginField| {
            field.autocomplete.is_empty()
                || field.autocomplete.eq_ignore_ascii_case("off")
                || field.autocomplete.eq_ignore_ascii_case("on")
        };
        let identifier = if password.autocomplete.eq_ignore_ascii_case("current-password") {
            match first {
                Some((index, _)) if declared.next().is_none() => index,
                _ => continue,
            }
        } else if let [identifier] = candidate.identifiers.as_slice()
            && unmarked(identifier) && unmarked(password)
            && identifier.name.eq_ignore_ascii_case("username")
            && password.name.eq_ignore_ascii_case("password")
        {
            0
        } else {
            continue;
        };
        if matched.replace(LoginTarget { form, identifier }).is_some() {
            return None;
        }
    }
    matched.filter(|target| {
        let form = &forms[target.form];
        form.identifiers[target.identifier].empty && form.passwords[0].empty
    })
}

#[derive(PartialEq, Eq)]
pub struct Target {
    origin: Origin,
    document: String,
    browser_revision: u64,
    document_witness: String,
    login: LoginTarget,
}

impl Target {
    pub fn login(&self) -> LoginTarget {
        self.login
    }

    /// The transport samples the document and its browser observation revision.
    pub fn new(
        origin: &str,
        document: String,
        browser_revision: u64,
        document_witness: String,
        forms: &[LoginForm],
    ) -> Result<Self, CoreError> {
        let parsed = https_origin(origin).ok_or(CoreError::InvalidArgument)?;
        if parsed.ascii_serialization() != origin
            || document.is_empty()
            || document.len() > 128
            || document_witness.is_empty()
            || document_witness.len() > 64
        {
            return Err(CoreError::InvalidArgument);
        }
        Ok(Self {
            origin: parsed,
            document,
            browser_revision,
            document_witness,
            login: select_login_target(origin, forms).ok_or(CoreError::UnsupportedFormat)?,
        })
    }
}

#[derive(serde::Serialize)]
pub struct Candidate {
    pub title: Option<String>,
    pub username: Option<String>,
}

pub struct Offer {
    pub request: u64,
    pub candidates: Vec<Candidate>,
}

pub struct Credential {
    pub username: Zeroizing<String>,
    pub password: Zeroizing<String>,
}

struct Pending {
    request: u64,
    target: Target,
    token: SessionToken,
    revision: u64,
    entries: Vec<String>,
    expires: Instant,
}

struct Delivered {
    request: u64,
    token: SessionToken,
    revision: u64,
}

/// One outstanding request per authenticated client connection. Dropping the
/// connection retires its offer. Pending requests never contain passwords.
#[derive(Default)]
pub struct Autofill {
    pending: Option<Pending>,
    delivered: Option<Delivered>,
}

impl Autofill {
    pub fn observe_target(
        &mut self,
        origin: &str,
        document: String,
        revision: u64,
        witness: String,
        forms: &[LoginForm],
    ) -> Result<Target, CoreError> {
        let target = Target::new(origin, document, revision, witness, forms);
        if target.is_err() {
            *self = Self::default();
        }
        target
    }

    pub fn prepare(
        &mut self,
        host: &CoreHost,
        token: SessionToken,
        target: Target,
        now: Instant,
        publish: impl FnOnce(Offer) -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        if self.delivered.is_some() {
            return Err(CoreError::Conflict);
        }
        self.pending = None;
        let (revision, entries, candidates) = host.query_document(token, |model, revision| {
            let mut offset = 0;
            let mut entries = Vec::new();
            let mut candidates = Vec::new();
            loop {
                // Normal search excludes descendants of the recycle bin.
                let (total, page) = model.search("", None, offset, MAX_PAGE_SIZE)?;
                if total > MAX_SCAN {
                    return Err(CoreError::ResourceLimit);
                }
                let count = page.len() as u64;
                for entry in page {
                    let url = match model.field_value(&entry.id, "URL") {
                        Ok(url) => Zeroizing::new(url),
                        Err(CoreError::NotFound | CoreError::ResourceLimit) => continue,
                        Err(error) => return Err(error),
                    };
                    if https_origin(&url).as_ref() != Some(&target.origin) {
                        continue;
                    }
                    if entries.len() == MAX_CANDIDATES {
                        return Err(CoreError::ResourceLimit);
                    }
                    entries.push(entry.id);
                    candidates.push(Candidate {
                        title: entry.title,
                        username: entry.username,
                    });
                }
                offset += count;
                if offset >= total {
                    return Ok((revision, entries, candidates));
                }
                if count == 0 {
                    return Err(CoreError::Internal);
                }
            }
        })?;
        let request = allocate_handle()?;
        host.publish_session_metadata(token, Some(revision), || {
            publish(Offer {
                request,
                candidates,
            })
        })?;
        if !entries.is_empty() {
            self.pending = Some(Pending {
                request,
                target,
                token,
                revision,
                entries,
                expires: now + LIFETIME,
            });
        }
        Ok(())
    }

    pub fn consume(
        &mut self,
        host: &CoreHost,
        token: SessionToken,
        request: u64,
        choice: usize,
        target: &Target,
        now: Instant,
        publish: impl FnOnce(Credential) -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        if self
            .pending
            .as_ref()
            .is_none_or(|pending| pending.request != request)
        {
            return Err(CoreError::NotFound);
        }
        let pending = self.pending.take().ok_or(CoreError::NotFound)?;
        if now >= pending.expires || token != pending.token {
            return Err(CoreError::StaleEpoch);
        }
        // Browser observations can change while the document ID and HTTPS
        // origin stay the same, for example after leaving and returning.
        if &pending.target != target {
            return Err(CoreError::Conflict);
        }
        let id = pending
            .entries
            .get(choice)
            .ok_or(CoreError::InvalidArgument)?;
        let credential = host.query_document(token, |model, revision| {
            if pending.revision != revision {
                return Err(CoreError::Conflict);
            }
            let username = Zeroizing::new(model.field_value(id, "UserName")?);
            let password = Zeroizing::new(model.field_value(id, "Password")?);
            if password.is_empty() {
                return Err(CoreError::NotFound);
            }
            Ok(Credential { username, password })
        })?;
        // This callback may only hand off the bounded response without blocking
        // or calling Core. A lock ordered first can never disclose the secret.
        let state = host.state()?;
        let session = state
            .sessions
            .get(&token.handle)
            .ok_or(CoreError::InvalidHandle)?;
        if session.epoch != token.epoch || session.document.is_none() {
            return Err(CoreError::StaleEpoch);
        }
        if session.revision != pending.revision {
            return Err(CoreError::Conflict);
        }
        let result = publish(credential);
        drop(state);
        result?;
        self.delivered = Some(Delivered {
            request,
            token,
            revision: pending.revision,
        });
        Ok(())
    }

    /// A browser receipt describes an already attempted write. A receipt can
    /// be published once, while the session and document revision still match.
    pub fn finish(
        &mut self,
        host: &CoreHost,
        token: SessionToken,
        request: u64,
        applied: bool,
        publish: impl FnOnce(bool) -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        if self
            .delivered
            .as_ref()
            .is_none_or(|receipt| receipt.request != request)
        {
            return Err(CoreError::NotFound);
        }
        let receipt = self.delivered.take().ok_or(CoreError::NotFound)?;
        if receipt.token != token {
            return Err(CoreError::StaleEpoch);
        }
        host.publish_session_metadata(token, Some(receipt.revision), || publish(applied))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn completion_requires_the_exact_request_and_a_live_session() {
        let host = CoreHost::default();
        let token = SessionToken { handle: 1, epoch: 1 };
        let mut fill = Autofill {
            pending: None,
            delivered: Some(Delivered { request: 7, token, revision: 0 }),
        };
        let reject_publish = |_| panic!("an invalid completion must not be published");
        assert_eq!(
            fill.finish(&host, token, 8, true, reject_publish),
            Err(CoreError::NotFound),
        );
        assert_eq!(
            fill.finish(&host, token, 7, true, reject_publish),
            Err(CoreError::InvalidHandle),
        );
        assert_eq!(
            fill.finish(&host, token, 7, true, reject_publish),
            Err(CoreError::NotFound),
        );
    }

    #[test]
    fn expired_or_replaced_browser_target_cannot_disclose_credentials() {
        let host = CoreHost::default();
        let token = SessionToken { handle: 1, epoch: 1 };
        let now = Instant::now();
        let target = |revision| {
            Target::new(
                "https://fill.example.invalid",
                "synthetic-document".into(),
                revision,
                "synthetic-witness".into(),
                &[LoginForm {
                    action_origin: "https://fill.example.invalid".into(),
                    has_action_override: false,
                    identifiers: vec![LoginField { name: String::new(), autocomplete: "username".into(), empty: true }],
                    passwords: vec![LoginField { name: String::new(), autocomplete: "current-password".into(), empty: true }],
                }],
            )
            .unwrap()
        };
        for (expires, browser_revision, expected) in [
            (now, 1, CoreError::StaleEpoch),
            (now + LIFETIME, 2, CoreError::Conflict),
        ] {
            let mut fill = Autofill {
                pending: Some(Pending {
                    request: 7,
                    target: target(1),
                    token,
                    revision: 0,
                    entries: vec!["synthetic-entry".into()],
                    expires,
                }),
                delivered: None,
            };
            let reject_publish = |_| panic!("revoked request reached publication");
            let observed = target(browser_revision);
            assert_eq!(
                fill.consume(&host, token, 7, 0, &observed, now, reject_publish),
                Err(expected),
            );
            assert_eq!(
                fill.consume(&host, token, 7, 0, &observed, now, reject_publish),
                Err(CoreError::NotFound),
            );
        }
    }
}
