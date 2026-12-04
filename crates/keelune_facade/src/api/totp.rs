//! Entry TOTP intents. Only code and validity time cross the bridge.
use super::session::{OpenErrorView, ReplyView, core};

pub struct TotpCodeView {
    pub code: String,
    pub valid_until_ms: i64,
}

fn now_ms() -> Result<i64, OpenErrorView> {
    let time = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|_| OpenErrorView::Io)?;
    i64::try_from(time.as_millis()).map_err(|_| OpenErrorView::Io)
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_read_totp(
    session: String,
    id: String,
) -> Result<Option<TotpCodeView>, OpenErrorView> {
    Ok(core()
        .workspace_read_totp(&session, &id, now_ms()?)?
        .map(|value| TotpCodeView {
            code: value.code.as_str().to_owned(),
            valid_until_ms: value.valid_until_ms,
        }))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_copy_totp(session: String, id: String) -> Result<ReplyView, OpenErrorView> {
    Ok(core().workspace_copy_totp(&session, &id, now_ms()?)?.into())
}
