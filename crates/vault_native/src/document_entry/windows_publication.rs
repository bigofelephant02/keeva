//! Win32 conditional publication. The caller owns authorization and recovery.
use super::document_stamp;
use std::{fs::File, io, path::PathBuf};
use vault_storage::windows_transaction::{
    ReplacementConflict, WindowsReplacement, open_rename_source, rename_noreplace, snapshot_matches,
};

pub(crate) fn transaction_file_stamp(
    file: &std::fs::File,
) -> Result<
    vault_storage::windows_transaction::WindowsFileStamp,
    vault_application::storage::StorageError,
> {
    use vault_application::storage::StorageError;
    let stamp = document_stamp(file).ok_or(StorageError::Unavailable)?;
    Ok(vault_storage::windows_transaction::WindowsFileStamp {
        volume: stamp.identity.volume,
        file_id: stamp.identity.identifier,
        last_write: stamp.last_write,
        change_time: stamp.change_time,
    })
}

pub(crate) struct PreparedReplacement {
    original: File,
    candidate: File,
    target: PathBuf,
    displaced: PathBuf,
}

impl PreparedReplacement {
    pub(crate) fn commit(
        &self,
        after_displacement: impl FnOnce() -> io::Result<()>,
    ) -> io::Result<()> {
        // Both files deny write and delete sharing. Only these exact handles
        // can move them. An outside creator in the gap wins the name, while
        // the previous ciphertext stays available for explicit reconciliation.
        rename_noreplace(&self.original, &self.displaced)?;
        let result =
            after_displacement().and_then(|()| rename_noreplace(&self.candidate, &self.target));
        if let Err(error) = result {
            // A failed restoration leaves the durable intent and prior bytes
            // for the next recovery. Never overwrite a file in either step.
            let _ = rename_noreplace(&self.original, &self.target);
            return if error.kind() == io::ErrorKind::AlreadyExists {
                Err(io::Error::other(ReplacementConflict))
            } else {
                Err(error)
            };
        }
        Ok(())
    }
}

pub(crate) fn prepare_replacement(
    replacement: WindowsReplacement<'_>,
    after_validation: impl FnOnce() -> io::Result<()>,
) -> io::Result<PreparedReplacement> {
    let conflict = || io::Error::other(ReplacementConflict);
    let open = |path| {
        open_rename_source(path).map_err(|error| {
            // A removed or substituted target cannot satisfy the observation.
            // A sharing violation leaves the existing recovery protocol in charge.
            if error.kind() == io::ErrorKind::NotFound
                || error.kind() == io::ErrorKind::InvalidInput
            {
                conflict()
            } else {
                error
            }
        })
    };
    let original = open(replacement.to)?;
    let candidate = open_rename_source(replacement.from)?;
    let observed = transaction_file_stamp(&original).map_err(io::Error::other)?;
    if observed != replacement.original_identity
        || !snapshot_matches(&original, replacement.original_hash)?
    {
        return Err(conflict());
    }
    if !snapshot_matches(&candidate, replacement.candidate_hash)? {
        return Err(io::ErrorKind::InvalidData.into());
    }
    after_validation()?;
    Ok(PreparedReplacement {
        original,
        candidate,
        target: replacement.to.to_owned(),
        displaced: replacement.displaced.to_owned(),
    })
}

pub(super) type NamespaceAction<'a> = Box<dyn FnOnce() -> std::io::Result<()> + 'a>;

pub(super) fn publish(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
    fence: impl FnOnce(NamespaceAction<'_>) -> std::io::Result<()>,
    checkpoint: impl Fn(&str) -> std::io::Result<()>,
) -> std::io::Result<()> {
    let Some(replacement) = mutation.replacement() else {
        return fence(Box::new(|| mutation.execute()));
    };
    let prepared = prepare_replacement(replacement, || checkpoint("NativeFilesVerified"))?;
    checkpoint("BeforeNativeCommit")?;
    fence(Box::new(|| {
        prepared.commit(|| checkpoint("OriginalDisplaced"))
    }))?;
    checkpoint("AfterNativeCommit")
}

pub(super) fn publish_save(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
    host: &vault_application::CoreHost,
    ticket: vault_application::save::SaveTicket,
    before_fence: impl FnOnce(),
    checkpoint: impl Fn(&str) -> std::io::Result<()>,
) -> std::io::Result<()> {
    publish(
        mutation,
        |action| {
            before_fence();
            host.save_publication(ticket, action)
                .map_err(|_| std::io::ErrorKind::PermissionDenied)?
        },
        checkpoint,
    )
}
