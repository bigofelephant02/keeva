//! Change the authenticated factors of one conditional save.
use crate::kdbx::writer::CertifiedSource;
use crate::kdbx::{MAX_PASSWORD_BYTES, ReadError, canonical_keyfile};

use super::super::{FileSelection, password_digest};
use super::operation::write_error;
use super::*;
use crate::kdbx::writer::PreparedCandidate;

#[derive(Clone, Copy)]
pub enum CredentialKeyFileChange {
    Keep,
    Remove,
    Replace { reference: Token },
}

pub struct CredentialChange {
    pub current_password: Zeroizing<String>,
    pub new_password: Zeroizing<String>,
    pub confirmation: Zeroizing<String>,
    pub key_file: CredentialKeyFileChange,
}

pub struct CredentialSaveRequest {
    pub reference: Token,
    pub reply: super::super::Reply,
}

#[derive(Clone)]
struct Factors {
    current: Zeroizing<[u8; 32]>,
    replacement: Zeroizing<[u8; 32]>,
    key_file: Option<Zeroizing<String>>,
}

#[derive(Clone)]
enum KeyFile {
    Keep,
    Remove,
    Replace(FileSelection),
}

#[derive(Clone)]
pub(super) struct Credentials {
    pub reference: Token,
    pub snapshot: Token,
    key_file: KeyFile,
    factors: Option<Factors>,
}

impl Credentials {
    pub(super) fn verify_selected_file(&self, bytes: &[u8]) -> Result<(), Error> {
        let expected = self
            .factors
            .as_ref()
            .and_then(|factors| factors.key_file.as_ref())
            .ok_or(Error::CredentialExpired)?;
        let observed = canonical_keyfile(bytes).map_err(|_| Error::CredentialKeyFile)?;
        if observed != *expected {
            return Err(Error::CredentialKeyFile);
        }
        Ok(())
    }

    pub(super) fn revoke(&mut self) {
        self.factors = None;
    }

    pub(super) fn update_recent(&self, target: &mut crate::recent::RecentVault) -> Option<String> {
        if let Some(registration) = &mut target.quick_unlock {
            registration.requires_password = true;
        }
        let previous = match &self.key_file {
            KeyFile::Keep => return None,
            KeyFile::Remove => target.key_file.take(),
            KeyFile::Replace(selection) => target.key_file.replace(selection.clone()),
        };
        previous
            .filter(|old| {
                target
                    .key_file
                    .as_ref()
                    .is_none_or(|new| old.reference != new.reference)
            })
            .map(|old| old.reference)
    }

    pub(super) fn new_key_file_reference(&self) -> Option<&str> {
        match &self.key_file {
            KeyFile::Replace(selection) => Some(&selection.reference),
            KeyFile::Keep | KeyFile::Remove => None,
        }
    }

    fn replacement_factor<'a>(&'a self, current: Option<&'a str>) -> Option<&'a str> {
        match &self.key_file {
            KeyFile::Keep => current,
            KeyFile::Remove => None,
            KeyFile::Replace(_) => self
                .factors
                .as_ref()?
                .key_file
                .as_ref()
                .map(|file| file.as_str()),
        }
    }

    pub(super) fn verify_factors(&self, current: SaveFactors) -> Result<SaveFactors, Error> {
        let factors = self.factors.as_ref().ok_or(Error::ReadbackUnavailable)?;
        let key_file = match self.key_file {
            KeyFile::Keep => current.key_file,
            KeyFile::Remove => None,
            KeyFile::Replace(_) => factors.key_file.clone(),
        };
        Ok(SaveFactors {
            digest: factors.replacement.clone(),
            key_file,
            kdf_key: None,
        })
    }

    pub(super) fn prepare(
        &self,
        encrypted: &[u8],
        original_key_file: Option<&Zeroizing<String>>,
        cached: Option<&crate::kdbx::Kdbx4TransformedKey>,
        resident_charge: usize,
    ) -> Result<PreparedCandidate, Error> {
        let factors = self.factors.as_ref().ok_or(Error::CredentialExpired)?;
        let original_key_file = original_key_file.map(|file| file.as_str());
        let source = CertifiedSource::open_cached_with_resident_charge(
            encrypted,
            &factors.current,
            original_key_file,
            cached,
            resident_charge,
        )
        .map_err(|error| match error {
            WriteError::Read(ReadError::WrongPassword) => Error::CredentialCurrentRejected,
            other => write_error(other),
        })?;
        let replacement_key_file = self.replacement_factor(original_key_file);
        if factors.current == factors.replacement && original_key_file == replacement_key_file {
            return Err(Error::NoChanges);
        }
        source
            .prepare_credential_candidate(&factors.replacement, replacement_key_file)
            .map_err(write_error)
    }
}

fn validate_change_inputs(change: &CredentialChange) -> Result<(), Error> {
    if change.current_password.len() > MAX_PASSWORD_BYTES
        || change.new_password.len() > MAX_PASSWORD_BYTES
        || change.confirmation.len() > MAX_PASSWORD_BYTES
    {
        return Err(Error::CredentialPasswordTooLong);
    }
    if change.new_password != change.confirmation {
        return Err(Error::CredentialConfirmationMismatch);
    }
    if change.new_password.is_empty() && matches!(change.key_file, CredentialKeyFileChange::Keep) {
        return Err(Error::CredentialEmptyPassword);
    }
    Ok(())
}

struct ValidatedChangeState<'a> {
    snapshot: Token,
    original: FileVersion,
    replacement: Option<(&'a FileSelection, &'a Zeroizing<String>)>,
}

fn validate_change_state<'a>(
    state: &'a State,
    session: &str,
    key_file: CredentialKeyFileChange,
    current_is_empty: bool,
) -> Result<ValidatedChangeState<'a>, Error> {
    if state.save.pending.is_some() {
        return Err(Error::Busy);
    }
    let vault = save_workspace(state, session)?;
    let snapshot = vault.snapshot;
    let original = state.non_draft_source(session)?;
    let replacement = match key_file {
        CredentialKeyFileChange::Keep | CredentialKeyFileChange::Remove => None,
        CredentialKeyFileChange::Replace { reference } => {
            Some(credential_picker::selected(state, session, reference)?)
        }
    };
    if state.save_in_progress() {
        return Err(Error::Busy);
    }
    let target = state.access.target.as_ref().ok_or(Error::Unavailable)?;
    if target.identity.as_ref() != Some(&original.identity) {
        return Err(Error::Conflict);
    }
    if !matches!(
        target.source,
        VaultSource::Local { .. } | VaultSource::WebDav { .. } | VaultSource::Dropbox { .. }
    ) {
        return Err(Error::Unsupported);
    }
    if current_is_empty && *vault.digest != *password_digest("") {
        return Err(Error::CredentialCurrentRequired);
    }
    Ok(ValidatedChangeState {
        snapshot,
        original,
        replacement,
    })
}

impl Core {
    /// Validate credential change inputs and read-only session eligibility without side effects.
    pub fn validate_credentials_change(
        &self,
        session: &str,
        change: &CredentialChange,
    ) -> Result<(), Error> {
        validate_change_inputs(change)?;
        let current_is_empty = change.current_password.is_empty();
        self.with(|state| {
            validate_change_state(state, session, change.key_file, current_is_empty)?;
            Ok(())
        })
    }

    pub fn request_credentials_save(
        &self,
        session: &str,
        change: CredentialChange,
    ) -> Result<CredentialSaveRequest, Error> {
        validate_change_inputs(&change)?;
        let current_is_empty = change.current_password.is_empty();
        let current = password_digest(&change.current_password);
        let replacement = if change.new_password.is_empty() {
            current.clone()
        } else {
            password_digest(&change.new_password)
        };
        let key_file_change = change.key_file;
        drop((
            change.current_password,
            change.new_password,
            change.confirmation,
        ));

        self.with(|state| {
            let ValidatedChangeState {
                snapshot,
                original,
                replacement: replacement_selection,
            } = validate_change_state(state, session, key_file_change, current_is_empty)?;
            let (key_file, replacement_factor) = match replacement_selection {
                None => match key_file_change {
                    CredentialKeyFileChange::Keep => (KeyFile::Keep, None),
                    CredentialKeyFileChange::Remove => (KeyFile::Remove, None),
                    CredentialKeyFileChange::Replace { .. } => unreachable!(),
                },
                Some((selection, factor)) => {
                    (KeyFile::Replace(selection.clone()), Some(factor.clone()))
                }
            };
            let reference = state.token();
            let operation = Operation::Credentials(Credentials {
                reference,
                snapshot,
                key_file,
                factors: Some(Factors {
                    current,
                    replacement,
                    key_file: replacement_factor,
                }),
            });
            let reply = self.start_save(state, session, operation, original)?;
            Ok(CredentialSaveRequest { reference, reply })
        })
    }

    pub fn retry_credentials_readback(
        &self,
        session: &str,
        reference: Token,
    ) -> Result<super::super::Reply, Error> {
        self.with(|state| {
            save_workspace(state, session)?;
            let pending = state.save.pending.as_ref().ok_or(Error::CredentialExpired)?;
            if !pending.is_unresolved() {
                return Err(Error::Busy);
            }
            self.retry_save(state, session, |operation| {
                matches!(operation, Operation::Credentials(credentials) if credentials.reference == reference)
            })?.ok_or(Error::CredentialExpired)
        })
    }
}
