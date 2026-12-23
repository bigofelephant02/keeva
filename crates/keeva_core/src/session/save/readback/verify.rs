use sha2::{Digest, Sha256};

use super::super::super::{Core, FileError, FileIdentity, FileRead, Token, draft, kdbx, workspace};
use super::super::{Error, FileVersion, Operation, SaveFactors, VerifiedModel, source_factors};
use crate::kdbx::writer::PreparedCandidate;
use crate::remote::{SourceMode, SourceRead};

pub(in crate::session::save) struct SaveRead {
    pub(in crate::session::save) token: Token,
    pub(in crate::session::save) phase: ReadKind,
    pub(in crate::session::save) session: String,
    pub(in crate::session::save) operation: Operation,
    pub(in crate::session::save) original: FileVersion,
    pub(in crate::session::save) expected_digest: Option<[u8; 32]>,
    pub(in crate::session::save) expected_identity: Option<FileIdentity>,
    pub(in crate::session::save) uncertain: bool,
    pub(in crate::session::save) read: SourceRead,
    pub(in crate::session::save) now_ms: u64,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(in crate::session::save) enum ReadKind {
    KeyFile,
    Original,
    Published,
}

pub(in crate::session::save) enum VerifiedRead {
    KeyFile,
    Candidate {
        candidate: Box<PreparedCandidate>,
        expected_digest: [u8; 32],
        factors: Box<SaveFactors>,
    },
    Published {
        model: Option<Box<VerifiedModel>>,
        version: FileVersion,
        ciphertext: zeroize::Zeroizing<Vec<u8>>,
        updated_at_ms: u64,
    },
    UncertainCandidate,
    UncertainOriginal,
}

pub(super) enum PrewriteRead {
    KeyFile,
    Candidate {
        candidate: Box<PreparedCandidate>,
        expected_digest: [u8; 32],
        factors: Box<SaveFactors>,
    },
}

pub(in crate::session::save) struct PublishedRead {
    pub(in crate::session::save) model: Option<Box<VerifiedModel>>,
    pub(in crate::session::save) version: FileVersion,
    pub(in crate::session::save) ciphertext: zeroize::Zeroizing<Vec<u8>>,
    pub(in crate::session::save) updated_at_ms: u64,
}

pub(super) fn resolve_draft_save_outcome(
    operation: &Operation,
    session: &str,
    db: &keepass::Database,
    draft_origin: Option<(bool, uuid::Uuid)>,
    pre_save_nav: Option<&(workspace::Scope, bool)>,
) -> Option<draft::SaveOutcome> {
    let Operation::Draft {
        entry: entry_uuid, ..
    } = operation
    else {
        return None;
    };
    let (newly_created, initial_group) = draft_origin?;
    let entry = db.entry(keepass::db::EntryId::from_uuid(*entry_uuid))?;
    let group_id = entry.parent().id();
    let group = group_id.uuid().to_string();
    let (current_scope, was_favorite) = pre_save_nav?;
    let entry_visible_in_current = match current_scope {
        workspace::Scope::All => !crate::view::is_group_in_recycle_bin(db, group_id),
        workspace::Scope::Group(id) => group == *id,
        workspace::Scope::Favorites => {
            *was_favorite && !crate::view::is_group_in_recycle_bin(db, group_id)
        }
        workspace::Scope::Totp => {
            !crate::view::is_group_in_recycle_bin(db, group_id)
                && entry
                    .fields
                    .get(crate::session::totp::FIELD)
                    .is_some_and(|v| crate::totp::accepts_configuration(v.get()))
        }
        workspace::Scope::Tag(tag) => {
            !crate::view::is_group_in_recycle_bin(db, group_id)
                && entry.tags.iter().any(|t| t == tag)
        }
        workspace::Scope::Recycle => crate::view::bin(db) == Some(group_id),
    };
    Some(draft::SaveOutcome::resolve(
        format!("{session}/{entry_uuid}"),
        group,
        newly_created,
        Some(initial_group),
        current_scope,
        entry_visible_in_current,
    ))
}

enum PublishedCheck {
    UncertainOriginal,
    Verified {
        version: FileVersion,
        bytes: zeroize::Zeroizing<Vec<u8>>,
        writable: Option<bool>,
        mode: SourceMode,
    },
}

impl Core {
    pub(in crate::session::save) fn process_save_read(
        &self,
        mut task: SaveRead,
    ) -> Result<VerifiedRead, Error> {
        let identity = task
            .read
            .file
            .identity
            .take()
            .filter(|id| !id.scope.is_empty() && !id.value.is_empty());
        match task.phase {
            ReadKind::KeyFile => Self::process_keyfile_read(&task, identity),
            ReadKind::Original => self.process_original_read(&task, identity),
            ReadKind::Published => self.process_published_read(task, identity),
        }
    }

    fn process_keyfile_read(
        task: &SaveRead,
        identity: Option<FileIdentity>,
    ) -> Result<VerifiedRead, Error> {
        let id = identity.ok_or(Error::CredentialKeyFile)?;
        if id == task.original.identity {
            return Err(Error::CredentialSameFile);
        }
        let bytes = &task.read.file.bytes;
        if bytes.len() > kdbx::MAX_KEYFILE_BYTES {
            return Err(Error::CredentialKeyFile);
        }
        let Operation::Credentials(credentials) = &task.operation else {
            return Err(Error::Stale);
        };
        credentials.verify_selected_file(bytes)?;
        Ok(VerifiedRead::KeyFile)
    }

    fn process_original_read(
        &self,
        task: &SaveRead,
        identity: Option<FileIdentity>,
    ) -> Result<VerifiedRead, Error> {
        let file = &task.read.file;
        if file.writable == Some(false) || task.read.mode != SourceMode::Online {
            return Err(Error::Publish(FileError::PermissionDenied));
        }
        if file.bytes.len() > kdbx::MAX_DATABASE_BYTES {
            return Err(Error::Limit);
        }
        let mut observed = FileVersion::observed(identity.ok_or(Error::Unavailable)?, &file.bytes);
        observed.remote_version = task.read.remote_version.clone();
        if observed != task.original {
            return Err(Error::ExternalModification);
        }
        let candidate =
            self.prepare_operation(&task.operation, &task.session, &observed, &file.bytes)?;
        if candidate.source_sha256() != &task.original.digest {
            return Err(Error::ExternalModification);
        }
        let mut factors = self.save_verify_factors(&task.operation, &task.session, &observed)?;
        // The readback must verify the candidate's own KDF output, never the source's.
        factors.kdf_key = Some(candidate.kdf_key().clone());
        let expected_digest = Sha256::digest(candidate.encrypted_bytes()).into();
        Ok(VerifiedRead::Candidate {
            candidate: Box::new(candidate),
            expected_digest,
            factors: Box::new(factors),
        })
    }

    fn process_published_read(
        &self,
        task: SaveRead,
        identity: Option<FileIdentity>,
    ) -> Result<VerifiedRead, Error> {
        let token = task.token;
        let uncertain = task.uncertain;
        let original_remote = task.original.remote_version.is_some();
        let now_ms = task.now_ms;
        let checked = Self::verify_published_read_bytes(task, identity)?;
        let PublishedCheck::Verified {
            version,
            bytes,
            writable,
            mode,
        } = checked
        else {
            return Ok(VerifiedRead::UncertainOriginal);
        };
        let model = self.decode_published_model(token, &version, &bytes, writable, mode)?;
        if uncertain && !original_remote {
            return Ok(VerifiedRead::UncertainCandidate);
        }
        Ok(VerifiedRead::Published {
            model,
            version,
            ciphertext: bytes,
            updated_at_ms: now_ms,
        })
    }

    fn verify_published_read_bytes(
        task: SaveRead,
        identity: Option<FileIdentity>,
    ) -> Result<PublishedCheck, Error> {
        let SourceRead {
            file,
            remote_version,
            mode,
        } = task.read;
        let FileRead {
            bytes, writable, ..
        } = file;
        if bytes.len() > kdbx::MAX_DATABASE_BYTES {
            return Err(Error::ReadbackUnavailable);
        }
        let observed_digest: [u8; 32] = Sha256::digest(&bytes).into();
        let expected_digest = task.expected_digest.ok_or(Error::ReadbackUnavailable)?;
        if task.uncertain
            && observed_digest == task.original.digest
            && identity.as_ref() == Some(&task.original.identity)
        {
            return Ok(PublishedCheck::UncertainOriginal);
        }
        if observed_digest != expected_digest {
            return Err(Error::ExternalModification);
        }
        let Some(observed_identity) = identity else {
            return Err(Error::OutcomeUncertain);
        };
        if task
            .expected_identity
            .as_ref()
            .is_some_and(|expected| expected != &observed_identity)
        {
            return Err(Error::OutcomeUncertain);
        }
        if task.original.remote_version.is_some() && observed_identity != task.original.identity {
            return Err(Error::ExternalModification);
        }
        Ok(PublishedCheck::Verified {
            version: FileVersion {
                identity: observed_identity,
                digest: observed_digest,
                remote_version,
            },
            bytes,
            writable,
            mode,
        })
    }

    fn decode_published_model(
        &self,
        token: Token,
        version: &FileVersion,
        bytes: &[u8],
        writable: Option<bool>,
        mode: SourceMode,
    ) -> Result<Option<Box<VerifiedModel>>, Error> {
        let (factors, resident_charge, verified_database) = self.with(|state| {
            let pending = state
                .save
                .pending
                .as_mut()
                .filter(|save| save.token == token && save.epoch == state.epoch);
            let (factors, verified) = match pending {
                Some(save) => (
                    save.verify_factors(),
                    save.take_verified_database(&version.digest),
                ),
                None => (None, None),
            };
            let charge = match &state.unlocked {
                Some(v) => v.database.heap_allocation_charge().unwrap_or(usize::MAX),
                None => 0,
            };
            (factors, charge, verified)
        });
        let Some(factors) = factors else {
            return Ok(None);
        };
        let key = factors.key_file.as_deref().map(String::as_str);
        // After verify_published_read_bytes proves ciphertext SHA-256 and file identity match
        // the candidate just roundtrip-verified by writer::prepare_using, reuse that Database
        // while staying within MAX_PARSE_BYTES; otherwise fall back to full readback decode.
        let (database, kdf_key) = match (verified_database, factors.kdf_key.clone()) {
            (Some(database), Some(kdf_key))
                if database
                    .heap_allocation_charge()
                    .and_then(|charge| resident_charge.checked_add(charge))
                    .is_some_and(|total| total <= kdbx::MAX_PARSE_BYTES) =>
            {
                (*database, kdf_key)
            }
            _ => kdbx::read_with_canonical_factors_cached_within_budget(
                bytes,
                &factors.digest,
                key,
                factors.kdf_key.as_ref(),
                resident_charge,
            )
            .map_err(|_| Error::ReadbackUnavailable)?,
        };
        let draft_auth = (writable == Some(true) && mode == SourceMode::Online)
            .then(|| {
                draft::Authenticated::new(
                    version.identity.clone(),
                    version.remote_version.clone(),
                    bytes,
                    &factors.digest,
                    key,
                )
            })
            .flatten()
            .map(|auth| auth.with_kdf_key(Some(kdf_key)));
        Ok(Some(Box::new(VerifiedModel {
            database,
            draft_auth,
            digest: factors.digest,
            key_file: factors.key_file,
        })))
    }

    fn save_verify_factors(
        &self,
        operation: &Operation,
        session: &str,
        original: &FileVersion,
    ) -> Result<SaveFactors, Error> {
        let current = self.with(|state| {
            source_factors(super::super::save_workspace(state, session)?, original)
        })?;
        match operation {
            Operation::Credentials(credentials) => credentials.verify_factors(current),
            _ => Ok(current),
        }
    }
}
