//! Read the standard KeePassXC `otp` field without exporting the URI or seed.
use keepass::db::EntryRef;

use super::{
    ClipboardField, ClipboardSource, Core, OpenError, Reply,
    workspace::{entry_ref, unlocked},
};
pub use crate::totp::Code;
pub(super) use crate::totp::{accepts_configuration, prepare_configuration};

pub(super) const FIELD: &str = "otp";

fn current_code(entry: &EntryRef<'_>, now_ms: i64) -> Option<Code> {
    crate::totp::code_at(entry.fields.get(FIELD)?.get(), now_ms)
}

impl Core {
    pub fn workspace_read_totp(
        &self,
        session: &str,
        id: &str,
        now_ms: i64,
    ) -> Result<Option<Code>, OpenError> {
        self.with(|s| {
            let entry = entry_ref(unlocked(s, session)?, id)?;
            Ok(current_code(&entry, now_ms))
        })
    }

    pub fn workspace_copy_totp(
        &self,
        session: &str,
        id: &str,
        now_ms: i64,
    ) -> Result<Reply, OpenError> {
        self.with(|s| {
            let code = {
                let entry = entry_ref(unlocked(s, session)?, id)?;
                current_code(&entry, now_ms).ok_or(OpenError::NoSuchItem)?
            };
            s.copy_text(code.code, ClipboardSource::Entry, ClipboardField::Totp)
        })
    }
}
