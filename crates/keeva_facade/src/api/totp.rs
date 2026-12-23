//! Entry TOTP intents. Only code and validity time cross the bridge.
use super::session::{OpenErrorView, core};
use super::ui::{CommandResultView, dispatch_reply};

pub struct TotpCodeView {
    pub code: String,
    pub valid_until_ms: i64,
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_read_totp(
    session: String,
    id: String,
) -> Result<Option<TotpCodeView>, OpenErrorView> {
    Ok(core()
        .workspace_read_totp_now(&session, &id)?
        .map(|value| TotpCodeView {
            code: value.code.as_str().to_owned(),
            valid_until_ms: value.valid_until_ms,
        }))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_copy_totp(
    session: String,
    id: String,
) -> Result<CommandResultView, OpenErrorView> {
    Ok(dispatch_reply(
        core().workspace_copy_totp_now(&session, &id)?,
    ))
}
