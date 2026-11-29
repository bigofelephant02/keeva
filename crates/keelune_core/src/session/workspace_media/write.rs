//! Single-version deletion using a confirmed reference from the read snapshot.
use keepass::db::EntryId;
use sha2::{Digest, Sha256};

use crate::{
    FileIdentity,
    kdbx::{
        MAX_DATABASE_BYTES,
        writer::{CertifiedSource, PreparedCandidate, WriteError},
    },
    session::draft::editable_group,
};

use super::{Core, OpenError, Unlocked, resolve_version, unlocked};

struct HistoryDeletion {
    session: String,
    entry: String,
    version: String,
}

#[derive(Debug, PartialEq, Eq)]
enum HistoryWriteError {
    Access(OpenError),
    Recycled,
    ConfirmationRequired,
    UnboundSource,
    Write(WriteError),
}

impl HistoryDeletion {
    fn target(&self, vault: &Unlocked) -> Result<(EntryId, usize), HistoryWriteError> {
        let (index, version) = resolve_version(vault, &self.entry, &self.version)
            .map_err(HistoryWriteError::Access)?;
        if !editable_group(&vault.database, version.parent().id().uuid()) {
            return Err(HistoryWriteError::Recycled);
        }
        Ok((version.id(), index))
    }
}

impl Core {
    fn plan_history_deletion(
        &self,
        session: &str,
        entry: &str,
        version: &str,
    ) -> Result<HistoryDeletion, HistoryWriteError> {
        self.with(|state| {
            let vault = unlocked(state, session).map_err(HistoryWriteError::Access)?;
            let request = HistoryDeletion {
                session: session.to_owned(),
                entry: entry.to_owned(),
                version: version.to_owned(),
            };
            request.target(vault)?;
            Ok(request)
        })
    }

    fn prepare_history_deletion(
        &self,
        request: &HistoryDeletion,
        confirmed: bool,
        identity: &FileIdentity,
        encrypted: &[u8],
    ) -> Result<PreparedCandidate, HistoryWriteError> {
        if !confirmed {
            return Err(HistoryWriteError::ConfirmationRequired);
        }
        if encrypted.len() > MAX_DATABASE_BYTES {
            return Err(HistoryWriteError::Write(WriteError::ResourceLimit));
        }
        let base = Sha256::digest(encrypted).into();
        let (target, digest, key_file) = self.with(|state| {
            let vault = unlocked(state, &request.session).map_err(HistoryWriteError::Access)?;
            let target = request.target(vault)?;
            let auth = vault
                .draft_auth
                .as_ref()
                .ok_or(HistoryWriteError::UnboundSource)?;
            let factor = auth
                .authorized_source_factor(identity, &base)
                .map_err(|_| HistoryWriteError::Write(WriteError::SourceChanged))?;
            Ok((target, vault.digest.clone(), factor))
        })?;
        let source = CertifiedSource::open(
            encrypted,
            &digest,
            key_file.as_ref().map(|factor| factor.as_str()),
        )
        .map_err(HistoryWriteError::Write)?;
        drop((digest, key_file));
        let (entry, version) = target;
        let candidate = source
            .prepare(|database| {
                if !database.remove_entry_history(entry, version) {
                    return Err(WriteError::Edit);
                }
                Ok(())
            })
            .map_err(HistoryWriteError::Write)?;
        self.with(|state| {
            let vault = unlocked(state, &request.session).map_err(HistoryWriteError::Access)?;
            request.target(vault)?;
            Ok(candidate)
        })
    }
}

#[cfg(test)]
mod tests;
