//! Entry TOTP intents. Only code and validity time cross the bridge.
use super::session::{OpenErrorView, core};
use super::ui::{CommandResultView, dispatch_reply};

pub struct TotpCodeView {
    pub code: String,
    pub next_code: String,
    pub valid_until_ms: i64,
    pub period: u32,
    pub digits: u8,
}

pub struct EntryTotpCodeView {
    pub id: String,
    pub code: TotpCodeView,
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
            next_code: value.next_code.as_str().to_owned(),
            valid_until_ms: value.valid_until_ms,
            period: value.period,
            digits: value.digits,
        }))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_read_totp_codes(
    session: String,
    ids: Vec<String>,
) -> Result<Vec<EntryTotpCodeView>, OpenErrorView> {
    Ok(core()
        .workspace_read_totp_codes_now(&session, &ids)?
        .into_iter()
        .map(|entry| EntryTotpCodeView {
            id: entry.id,
            code: TotpCodeView {
                code: entry.code.code.as_str().to_owned(),
                next_code: entry.code.next_code.as_str().to_owned(),
                valid_until_ms: entry.code.valid_until_ms,
                period: entry.code.period,
                digits: entry.code.digits,
            },
        })
        .collect())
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
