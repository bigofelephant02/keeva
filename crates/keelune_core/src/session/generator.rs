//! Keep generated candidates bound to the active session.
use super::{ClipboardField, ClipboardSource, Core, Reply, State, Token, Unlocked};
use crate::credential_generator;
pub use crate::credential_generator::{LIMITS, Limits, Request, Separator};
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidOptions,
    StaleSession,
    CandidateExpired,
    RandomUnavailable,
}

impl From<credential_generator::Error> for Error {
    fn from(error: credential_generator::Error) -> Self {
        match error {
            credential_generator::Error::InvalidOptions => Self::InvalidOptions,
            credential_generator::Error::RandomUnavailable => Self::RandomUnavailable,
        }
    }
}

#[derive(Clone)]
pub struct Candidate {
    pub id: Token,
    pub value: Zeroizing<String>,
    pub entropy_bits: u32,
}

fn active<'a>(state: &'a mut State, session: &str) -> Result<&'a mut Unlocked, Error> {
    state
        .unlocked
        .as_mut()
        .filter(|unlocked| unlocked.workspace == session)
        .ok_or(Error::StaleSession)
}

impl Core {
    pub fn generator_generate(&self, session: &str, request: Request) -> Result<Candidate, Error> {
        self.with(|state| {
            active(state, session)?.generator = None;
            let (value, entropy_bits) = credential_generator::generate(request)?;
            let candidate = Candidate {
                id: state.token(),
                value,
                entropy_bits,
            };
            active(state, session)?.generator = Some(candidate.clone());
            Ok(candidate)
        })
    }

    pub fn generator_copy(&self, session: &str, id: Token) -> Result<Reply, Error> {
        self.with(|state| {
            let value = active(state, session)?
                .generator
                .as_ref()
                .filter(|candidate| candidate.id == id)
                .ok_or(Error::CandidateExpired)?
                .value
                .clone();
            state
                .copy_text(
                    value,
                    ClipboardSource::Generator,
                    ClipboardField::GeneratedPassword,
                )
                .map_err(|_| Error::StaleSession)
        })
    }

    pub fn generator_discard(&self, session: &str, id: Token) {
        self.with(|state| {
            if let Ok(unlocked) = active(state, session)
                && unlocked
                    .generator
                    .as_ref()
                    .is_some_and(|candidate| candidate.id == id)
            {
                unlocked.generator = None;
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::{
        super::{Effect, tests::unlocked},
        Error, Request,
    };

    fn default_random() -> Request {
        Request::Random {
            length: 24,
            classes: 15,
            exclude_similar: true,
            excluded: "@#/".into(),
        }
    }

    #[test]
    fn excluded_classes_and_invalid_lengths_revoke_old_candidate() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        let first = core
            .generator_generate(&session, default_random())
            .unwrap()
            .id;
        for (length, classes, excluded) in [
            (8, 0, ""),
            (7, 15, ""),
            (129, 15, ""),
            (8, 16, ""),
            (8, 4, "0123456789"),
            (8, 15, "密码"),
        ] {
            let request = Request::Random {
                length,
                classes,
                exclude_similar: true,
                excluded: excluded.into(),
            };
            assert_eq!(
                core.generator_generate(&session, request).err(),
                Some(Error::InvalidOptions)
            );
        }
        assert_eq!(
            core.generator_copy(&session, first).err(),
            Some(Error::CandidateExpired)
        );
    }

    #[test]
    fn copy_uses_one_time_clipboard_handoff_and_revokes_on_lock() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        let first = core.generator_generate(&session, default_random()).unwrap();
        let current = core.generator_generate(&session, default_random()).unwrap();
        assert_ne!(first.id, current.id);
        assert_eq!(
            core.generator_copy(&session, first.id).err(),
            Some(Error::CandidateExpired)
        );
        core.generator_discard(&session, first.id);
        let copy_token = |id| {
            let reply = core.generator_copy(&session, id).unwrap();
            match reply.effects.last() {
                Some(Effect::ClipboardWrite { token, text, .. }) => {
                    assert!(text.as_str() == current.value.as_str());
                    *token
                }
                _ => panic!("expected clipboard write"),
            }
        };
        let token = copy_token(current.id);
        assert!(core.claim_effect(token));
        assert!(!core.claim_effect(token));
        let receipt = core.report(
            crate::Outcome::ClipboardWritten {
                token,
                clipboard_token: Some("generator-copy".into()),
            },
            100,
        );
        assert_eq!(
            receipt.events,
            vec![crate::Event::ClipboardCopied(crate::ClipboardCopyInfo {
                source: crate::ClipboardSource::Generator,
                field: crate::ClipboardField::GeneratedPassword,
                clear_after_ms: 30_000,
            })]
        );
        let token = copy_token(current.id);
        core.lock();
        assert!(!core.claim_effect(token));
        assert_eq!(
            core.generator_copy(&session, current.id).err(),
            Some(Error::StaleSession)
        );
        assert_eq!(
            core.generator_generate(&session, default_random()).err(),
            Some(Error::StaleSession)
        );
    }
}
