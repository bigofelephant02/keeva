//! Redacted browser passkey confirmation metadata. No credential or response material.
use super::passkey_session::{PasskeyBlockReason, PasskeyCreateCandidate, PasskeySessionError};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WebPasskeyCreatePhase {
    PendingConfirm,
    Saving,
    ReadbackUncertain,
    Completed { entry: String, group: String },
    Failed { error: PasskeySessionError },
}

#[derive(Clone, PartialEq, Eq)]
pub struct WebPasskeyCreateView {
    pub session_id: String,
    pub request_id: String,
    pub session: String,
    pub rp_id: String,
    pub rp_name: String,
    pub origin_label: String,
    pub username: String,
    pub user_display_name: Option<String>,
    pub prefill_title: String,
    pub prefill_username: String,
    pub prefill_url: String,
    pub candidates: Vec<PasskeyCreateCandidate>,
    pub phase: WebPasskeyCreatePhase,
    pub can_save: bool,
    pub block_reason: Option<PasskeyBlockReason>,
}

impl std::fmt::Debug for WebPasskeyCreateView {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("WebPasskeyCreateView")
            .field("phase", &self.phase)
            .field("candidate_count", &self.candidates.len())
            .field("can_save", &self.can_save)
            .field("block_reason", &self.block_reason)
            .finish_non_exhaustive()
    }
}
