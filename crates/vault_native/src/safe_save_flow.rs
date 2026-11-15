//! Shared save decisions. The caller supplies the live platform scopes.
use crate::Status;
use vault_application::{CoreHost, SessionToken, save::SaveStatus, storage::EncryptedSnapshot};

pub(crate) struct SaveFlow<'a> {
    pub host: &'a CoreHost,
    pub token: SessionToken,
    pub binding: u64,
    pub authority: u64,
    pub revision: u64,
    pub initially_clean: bool,
    pub automatic_backup: bool,
}

impl SaveFlow<'_> {
    pub(crate) fn run<S>(
        &self,
        read: impl FnOnce() -> Result<(EncryptedSnapshot, S), Status>,
        check: impl FnOnce(&S) -> Result<(), Status>,
        backup: impl FnOnce(&S, &[u8]) -> Result<(), Status>,
        commit: impl FnOnce() -> Result<(), Status>,
    ) -> Result<Option<SaveStatus>, Status> {
        let state = self.host.save_status(self.binding).map_err(Status::from)?;
        if state.revision != self.revision
            || (self.initially_clean && !state.is_clean_at(self.revision))
        {
            eprintln!("[save-conflict] stage=save-scope reason=state-changed");
            return Err(Status::Conflict);
        }
        let (original, scope) = read()?;
        self.host
            .save_check_base(self.binding, &original)
            .map_err(|error| {
                eprintln!("[save-conflict] stage=base-check");
                Status::from(error)
            })?;
        if state.is_clean_at(self.revision) {
            check(&scope)?;
            return self
                .host
                .save_confirm_clean(
                    self.token,
                    self.binding,
                    self.authority,
                    self.revision,
                    &original,
                )
                .map(Some)
                .map_err(Status::from);
        }
        if self.automatic_backup {
            backup(&scope, &original.bytes)?;
        }
        drop(original);
        commit()?;
        Ok(None)
    }
}
