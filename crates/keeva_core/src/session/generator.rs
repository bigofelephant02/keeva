//! Keep standalone and editor candidates separate.
use super::{ClipboardField, ClipboardSource, Core, Reply, State, Token, draft::Revision};
use crate::credential_generator;
pub use crate::credential_generator::{LIMITS, Limits, Request, Separator};
use zeroize::Zeroizing;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CharacterClass {
    Uppercase,
    Lowercase,
    Digits,
    Symbols,
}

impl CharacterClass {
    pub const ALL: [Self; 4] = [
        Self::Uppercase,
        Self::Lowercase,
        Self::Digits,
        Self::Symbols,
    ];

    pub const fn bit(self) -> u8 {
        match self {
            Self::Uppercase => 1,
            Self::Lowercase => 2,
            Self::Digits => 4,
            Self::Symbols => 8,
        }
    }
}

/// Authoritative random password character-class selection and toggle validation.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CharacterClasses {
    pub uppercase: bool,
    pub lowercase: bool,
    pub digits: bool,
    pub symbols: bool,
}

impl Default for CharacterClasses {
    fn default() -> Self {
        Self::ALL
    }
}

impl CharacterClasses {
    pub const ALL: Self = Self {
        uppercase: true,
        lowercase: true,
        digits: true,
        symbols: true,
    };

    pub fn from_bits(bits: u8) -> Result<Self, Error> {
        if bits == 0 || (bits & !LIMITS.default_classes) != 0 {
            return Err(Error::InvalidOptions);
        }
        Ok(Self {
            uppercase: (bits & CharacterClass::Uppercase.bit()) != 0,
            lowercase: (bits & CharacterClass::Lowercase.bit()) != 0,
            digits: (bits & CharacterClass::Digits.bit()) != 0,
            symbols: (bits & CharacterClass::Symbols.bit()) != 0,
        })
    }

    pub fn validate(self) -> Result<Self, Error> {
        if self.uppercase || self.lowercase || self.digits || self.symbols {
            Ok(self)
        } else {
            Err(Error::InvalidOptions)
        }
    }

    pub fn bits(self) -> Result<u8, Error> {
        self.validate()?;
        let mut out = 0u8;
        for class in CharacterClass::ALL {
            if self.contains(class) {
                out |= class.bit();
            }
        }
        Ok(out)
    }

    pub const fn contains(self, class: CharacterClass) -> bool {
        match class {
            CharacterClass::Uppercase => self.uppercase,
            CharacterClass::Lowercase => self.lowercase,
            CharacterClass::Digits => self.digits,
            CharacterClass::Symbols => self.symbols,
        }
    }

    pub fn toggle(mut self, class: CharacterClass, selected: bool) -> Result<Self, Error> {
        match class {
            CharacterClass::Uppercase => self.uppercase = selected,
            CharacterClass::Lowercase => self.lowercase = selected,
            CharacterClass::Digits => self.digits = selected,
            CharacterClass::Symbols => self.symbols = selected,
        }
        self.validate()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidOptions,
    InvalidExcludedChars,
    EmptyCharacterClass,
    StaleSession,
    CandidateExpired,
    RandomUnavailable,
}

impl From<credential_generator::Error> for Error {
    fn from(error: credential_generator::Error) -> Self {
        match error {
            credential_generator::Error::InvalidOptions => Self::InvalidOptions,
            credential_generator::Error::InvalidExcludedChars => Self::InvalidExcludedChars,
            credential_generator::Error::EmptyCharacterClass => Self::EmptyCharacterClass,
            credential_generator::Error::RandomUnavailable => Self::RandomUnavailable,
        }
    }
}

#[derive(Clone)]
pub struct Candidate {
    pub(super) revision: Option<Revision>,
    pub id: Token,
    pub value: Zeroizing<String>,
    pub entropy_bits: u32,
}

impl State {
    fn generator_slot(&mut self, session: Option<&str>) -> Result<&mut Option<Candidate>, Error> {
        if !self.access.started || self.access.stopped {
            return Err(Error::StaleSession);
        }
        match session {
            None => Ok(&mut self.standalone_generator),
            Some(session) => self
                .unlocked
                .as_mut()
                .filter(|vault| vault.workspace == session)
                .map(|vault| &mut vault.generator)
                .ok_or(Error::StaleSession),
        }
    }
}

impl Core {
    pub fn generator_generate(
        &self,
        session: Option<&str>,
        request: Request,
    ) -> Result<Candidate, Error> {
        self.with(|state| {
            let id = state.token();
            let revision = session
                .and_then(|session| state.unlocked.as_ref()?.drafts.current_revision(session));
            let slot = state.generator_slot(session)?;
            *slot = None;
            if let Request::Random { classes, .. } = &request {
                CharacterClasses::from_bits(*classes)?;
            }
            let (value, entropy_bits) = credential_generator::generate(request)?;
            let candidate = Candidate {
                revision,
                id,
                value,
                entropy_bits,
            };
            *slot = Some(candidate.clone());
            Ok(candidate)
        })
    }

    pub fn generator_copy(&self, session: Option<&str>, id: Token) -> Result<Reply, Error> {
        self.with(|state| {
            let value = state
                .generator_slot(session)?
                .as_ref()
                .filter(|candidate| candidate.id == id)
                .ok_or(Error::CandidateExpired)?
                .value
                .clone();
            let vault_id =
                session.and_then(|_| state.access.target.as_ref().map(|vault| vault.id.clone()));
            Ok(state.queue_clipboard_write(
                value,
                ClipboardSource::Generator,
                ClipboardField::GeneratedPassword,
                vault_id,
            ))
        })
    }

    pub fn generator_discard(&self, session: Option<&str>, id: Token) {
        self.with(|state| {
            if let Ok(slot) = state.generator_slot(session) {
                slot.take_if(|candidate| candidate.id == id);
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
    fn standalone_copy_requires_a_running_app_and_expires_with_clipboard_ownership() {
        let core = crate::Core::new();
        assert_eq!(
            core.generator_generate(None, default_random()).err(),
            Some(Error::StaleSession)
        );
        let dir = crate::recent::tests::temp_dir();
        core.start(dir.clone());
        let first = core.generator_generate(None, default_random()).unwrap();
        let current = core.generator_generate(None, default_random()).unwrap();
        assert_eq!(
            core.generator_copy(None, first.id).err(),
            Some(Error::CandidateExpired)
        );
        core.generator_discard(None, first.id);
        let reply = core.generator_copy(None, current.id).unwrap();
        let [
            Effect::ClipboardWrite {
                token,
                text,
                concealed: true,
            },
        ] = reply.effects.as_slice()
        else {
            panic!("expected concealed clipboard write")
        };
        assert!(text.as_str() == current.value.as_str());
        assert!(core.claim_effect(*token));
        assert!(!core.claim_effect(*token));
        let owner = "synthetic-owner".to_owned();
        let receipt = core.report(
            crate::Outcome::ClipboardWritten {
                token: *token,
                clipboard_token: Some(owner.clone()),
            },
            10,
        );
        assert!(receipt.effects.contains(&Effect::WakeAt { at_ms: 30_010 }));
        let timeout = core.report(crate::Outcome::Woke, 30_010);
        assert!(timeout.effects.contains(&Effect::ClipboardClearIfToken {
            token: *token,
            clipboard_token: owner
        }));
        core.generator_discard(None, current.id);
        assert_eq!(
            core.generator_copy(None, current.id).err(),
            Some(Error::CandidateExpired)
        );
        let pending = core.generator_generate(None, default_random()).unwrap();
        core.shutdown();
        assert_eq!(
            core.generator_copy(None, pending.id).err(),
            Some(Error::StaleSession)
        );
        assert_eq!(
            core.generator_generate(None, default_random()).err(),
            Some(Error::StaleSession)
        );
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn screen_lock_on_welcome_dismisses_the_visible_standalone_candidate() {
        let core = crate::Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        let candidate = core.generator_generate(None, default_random()).unwrap();
        let reply = core.system_event(crate::SystemEvent::ScreenLocked);
        assert!(
            reply
                .events
                .contains(&crate::Event::Locked(crate::LockReason::ScreenLocked))
        );
        assert_eq!(
            core.generator_copy(None, candidate.id).err(),
            Some(Error::CandidateExpired)
        );
    }

    #[test]
    fn standalone_and_editor_candidates_are_isolated_and_lock_revokes_pending_copy() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        let standalone = core.generator_generate(None, default_random()).unwrap();
        let editor = core
            .generator_generate(Some(&session), default_random())
            .unwrap();
        assert_eq!(
            core.generator_copy(None, editor.id).err(),
            Some(Error::CandidateExpired)
        );
        assert_eq!(
            core.generator_copy(Some(&session), standalone.id).err(),
            Some(Error::CandidateExpired)
        );
        let reply = core.generator_copy(None, standalone.id).unwrap();
        let [Effect::ClipboardWrite { token, .. }] = reply.effects.as_slice() else {
            panic!("expected clipboard write")
        };
        core.lock();
        assert!(!core.claim_effect(*token));
        assert_eq!(
            core.generator_copy(None, standalone.id).err(),
            Some(Error::CandidateExpired)
        );
        let locked = core.generator_generate(None, default_random()).unwrap();
        assert!(core.generator_copy(None, locked.id).is_ok());
    }

    #[test]
    fn excluded_classes_and_invalid_lengths_revoke_old_candidate() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        let first = core
            .generator_generate(Some(&session), default_random())
            .unwrap()
            .id;
        let over_max = "a".repeat(usize::from(super::LIMITS.max_excluded_chars) + 1);
        for (length, classes, excluded, expected) in [
            (8, 0, "", Error::InvalidOptions),
            (7, 15, "", Error::InvalidOptions),
            (129, 15, "", Error::InvalidOptions),
            (8, 16, "", Error::InvalidOptions),
            (8, 4, "0123456789", Error::EmptyCharacterClass),
            (8, 15, "密码", Error::InvalidExcludedChars),
            (8, 15, over_max.as_str(), Error::InvalidExcludedChars),
        ] {
            let request = Request::Random {
                length,
                classes,
                exclude_similar: true,
                excluded: excluded.into(),
            };
            assert_eq!(
                core.generator_generate(Some(&session), request).err(),
                Some(expected)
            );
        }
        assert_eq!(
            core.generator_copy(Some(&session), first).err(),
            Some(Error::CandidateExpired)
        );
    }

    #[test]
    fn copy_uses_one_time_clipboard_handoff_and_revokes_on_lock() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        let first = core
            .generator_generate(Some(&session), default_random())
            .unwrap();
        let current = core
            .generator_generate(Some(&session), default_random())
            .unwrap();
        assert_ne!(first.id, current.id);
        assert_eq!(
            core.generator_copy(Some(&session), first.id).err(),
            Some(Error::CandidateExpired)
        );
        core.generator_discard(Some(&session), first.id);
        let copy_token = |id| {
            let reply = core.generator_copy(Some(&session), id).unwrap();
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
            core.generator_copy(Some(&session), current.id).err(),
            Some(Error::StaleSession)
        );
        assert_eq!(
            core.generator_generate(Some(&session), default_random())
                .err(),
            Some(Error::StaleSession)
        );
    }

    #[test]
    fn character_classes_centralize_toggle_and_bitmask_validation() {
        use super::{CharacterClass, CharacterClasses};
        let classes = CharacterClasses::ALL;
        assert_eq!(classes.bits(), Ok(15));
        let reduced = classes.toggle(CharacterClass::Symbols, false).unwrap();
        assert_eq!(reduced.bits(), Ok(7));
        let single = reduced
            .toggle(CharacterClass::Uppercase, false)
            .unwrap()
            .toggle(CharacterClass::Digits, false)
            .unwrap();
        assert_eq!(single.bits(), Ok(2));
        assert_eq!(
            single.toggle(CharacterClass::Lowercase, false),
            Err(Error::InvalidOptions)
        );
        assert_eq!(CharacterClasses::from_bits(0), Err(Error::InvalidOptions));
        assert_eq!(CharacterClasses::from_bits(31), Err(Error::InvalidOptions));
    }
}
