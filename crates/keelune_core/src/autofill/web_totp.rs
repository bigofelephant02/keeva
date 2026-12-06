//! Bounded browser image upload. Buffers are wiped on every terminal path.
#[cfg(test)]
mod tests {
    use super::*;
    use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};

    #[test]
    fn u_web_02_upload_enforces_declared_bounds_and_strict_encoding() {
        for (total, chunks, mime, expected) in [
            (0, 1, "image/png", "invalidUpload"),
            (1, 0, "image/png", "invalidUpload"),
            (1, 65, "image/png", "invalidUpload"),
            (2_097_153, 64, "image/png", "tooLarge"),
            (1, 1, "image/gif", "unsupportedFormat"),
            (32_769, 1, "image/png", "invalidUpload"),
        ] {
            assert!(
                Upload::begin(total, chunks, mime, 10).err() == Some(expected),
                "invalid declaration is rejected"
            );
        }
        let mut largest = Upload::begin(MAX_UPLOAD_BYTES, 64, "image/jpeg", 10)
            .expect("maximum valid declaration");
        let data = URL_SAFE_NO_PAD.encode([7; 32_768]);
        for index in 0..64 {
            let bytes = largest
                .chunk(index, &data, 11)
                .expect("maximum chunk accepted");
            assert!(
                bytes.is_some() == (index == 63),
                "only exact final chunk completes"
            );
        }
        for data in ["", "AA==", "AB", "a+", "a/", "AA\n"] {
            let mut upload = Upload::begin(1, 1, "image/png", 10).expect("valid declaration");
            assert!(
                upload.chunk(0, data, 11).is_err(),
                "noncanonical chunk is rejected"
            );
            assert!(
                upload.bytes.is_empty() && upload.finished,
                "failure drops the wiping buffer"
            );
        }
    }

    #[test]
    fn u_web_03_upload_rejects_duplicate_missing_bytes_and_timeout() {
        for (index, data, now, expected) in [
            (1, "AQ", 11, "invalidUpload"),
            (0, "AQI", 11, "invalidUpload"),
            (0, "AQ", 15_010, "timeout"),
            (0, "AQ", 9, "timeout"),
        ] {
            let mut upload = Upload::begin(1, 1, "image/png", 10).expect("valid declaration");
            assert!(
                upload.chunk(index, data, now).err() == Some(expected),
                "sequence and lifetime are enforced"
            );
            assert!(
                upload.bytes.is_empty() && upload.finished,
                "terminal failure releases all image bytes"
            );
        }
        let mut upload = Upload::begin(3, 2, "image/png", 10).expect("valid declaration");
        assert!(upload.chunk(0, "AQ", 11).is_ok());
        assert!(
            upload.chunk(0, "Ag", 12).is_err(),
            "duplicate chunk terminates upload"
        );
        let mut short = Upload::begin(3, 2, "image/png", 10).expect("valid declaration");
        assert!(short.chunk(0, "AQ", 11).is_ok());
        assert!(
            short.chunk(1, "Ag", 12).is_err(),
            "final total must be exact"
        );
    }

    #[test]
    fn u_web_01_upload_preserves_budget_and_sequence() {
        let mut upload = Upload::begin(3, 2, "image/png", 100).expect("valid declaration");
        assert!(matches!(
            upload.chunk(0, &URL_SAFE_NO_PAD.encode([1]), 101),
            Ok(None)
        ));
        let bytes = upload
            .chunk(1, &URL_SAFE_NO_PAD.encode([2, 3]), 102)
            .expect("complete upload")
            .expect("last chunk");
        assert!(bytes.as_slice() == [1, 2, 3], "upload order is preserved");
        assert!(
            upload.chunk(2, "AA", 103).is_err(),
            "completed upload cannot repeat"
        );
    }
}

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use zeroize::Zeroizing;

pub(crate) const UPLOAD_TIMEOUT_MS: u64 = 15_000;
pub(crate) const MAX_UPLOAD_BYTES: usize = 2 * 1024 * 1024;
const MAX_CHUNKS: u32 = 64;
const CHUNK_BYTES: usize = 32_768;

pub(crate) struct Upload {
    bytes: Zeroizing<Vec<u8>>,
    total: usize,
    chunks: u32,
    next: u32,
    started: u64,
    monotonic: std::time::Instant,
    finished: bool,
}

impl Upload {
    pub(crate) fn begin(
        total: usize,
        chunks: u32,
        mime: &str,
        now: u64,
    ) -> Result<Self, &'static str> {
        if total == 0 || chunks == 0 || chunks > MAX_CHUNKS {
            return Err("invalidUpload");
        }
        if total > MAX_UPLOAD_BYTES {
            return Err("tooLarge");
        }
        if !matches!(mime, "image/png" | "image/jpeg") {
            return Err("unsupportedFormat");
        }
        if total > chunks as usize * CHUNK_BYTES || total < chunks as usize {
            return Err("invalidUpload");
        }
        // The only image allocation has the declared final capacity. No secret
        // image bytes survive a reallocation or an abandoned upload.
        let mut bytes = Zeroizing::new(Vec::new());
        bytes.try_reserve_exact(total).map_err(|_| "unavailable")?;
        Ok(Self {
            bytes,
            total,
            chunks,
            next: 0,
            started: now,
            monotonic: std::time::Instant::now(),
            finished: false,
        })
    }

    pub(crate) fn deadline(&self) -> u64 {
        self.started.saturating_add(UPLOAD_TIMEOUT_MS)
    }

    pub(crate) fn expired(&self, now: u64) -> bool {
        !(self.started..self.deadline()).contains(&now)
            || self.monotonic.elapsed().as_millis() >= u128::from(UPLOAD_TIMEOUT_MS)
    }

    pub(crate) fn chunk(
        &mut self,
        index: u32,
        data: &str,
        now: u64,
    ) -> Result<Option<Zeroizing<Vec<u8>>>, &'static str> {
        let result = self.append(index, data, now);
        if result.is_err() {
            self.finished = true;
            self.bytes = Zeroizing::new(Vec::new());
        }
        result
    }

    fn append(
        &mut self,
        index: u32,
        data: &str,
        now: u64,
    ) -> Result<Option<Zeroizing<Vec<u8>>>, &'static str> {
        if self.expired(now) {
            return Err("timeout");
        }
        if self.finished
            || index != self.next
            || index >= self.chunks
            || data.is_empty()
            || data.len() > CHUNK_BYTES.div_ceil(3) * 4
            || data.contains('=')
        {
            return Err("invalidUpload");
        }
        // Decode to a fixed bounded scratch buffer; strict decoder rejects
        // padding, alternate alphabets and noncanonical trailing bits.
        let mut raw = Zeroizing::new([0u8; CHUNK_BYTES]);
        let count = URL_SAFE_NO_PAD
            .decode_slice(data, &mut *raw)
            .map_err(|_| "invalidUpload")?;
        if count == 0 || count > self.total.saturating_sub(self.bytes.len()) {
            return Err("invalidUpload");
        }
        self.bytes.extend_from_slice(&raw[..count]);
        self.next += 1;
        if self.next == self.chunks {
            if self.bytes.len() != self.total {
                return Err("invalidUpload");
            }
            self.finished = true;
            Ok(Some(std::mem::replace(
                &mut self.bytes,
                Zeroizing::new(Vec::new()),
            )))
        } else {
            if self.bytes.len() >= self.total {
                return Err("invalidUpload");
            }
            Ok(None)
        }
    }
}

/// Safe main-window status. Configuration secrets never cross this boundary.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WebTotpBindError {
    Unsupported,
    Unavailable,
    Busy,
    Denied,
    Cancelled,
    Timeout,
    ReadOnly,
    DraftActive,
    SaveBlocked,
    InvalidUpload,
    TooLarge,
    UnsupportedFormat,
    InvalidImage,
    NoQrFound,
    NotOtpAuth,
    UnsupportedHotp,
    MultipleQrCodes,
    InvalidConfig,
    SaveFailed,
    ReadbackUncertain,
}
impl WebTotpBindError {
    pub(crate) fn code(&self) -> &'static str {
        match self {
            Self::Unsupported => "unsupported",
            Self::Unavailable => "unavailable",
            Self::Busy => "busy",
            Self::Denied => "denied",
            Self::Cancelled => "cancelled",
            Self::Timeout => "timeout",
            Self::ReadOnly => "readOnly",
            Self::DraftActive => "draftActive",
            Self::SaveBlocked => "saveBlocked",
            Self::InvalidUpload => "invalidUpload",
            Self::TooLarge => "tooLarge",
            Self::UnsupportedFormat => "unsupportedFormat",
            Self::InvalidImage => "invalidImage",
            Self::NoQrFound => "noQrFound",
            Self::NotOtpAuth => "notOtpAuth",
            Self::UnsupportedHotp => "unsupportedHotp",
            Self::MultipleQrCodes => "multipleQrCodes",
            Self::InvalidConfig => "invalidConfig",
            Self::SaveFailed => "saveFailed",
            Self::ReadbackUncertain => "readbackUncertain",
        }
    }
    pub(crate) fn from_code(code: &str) -> Self {
        match code {
            "unsupported" => Self::Unsupported,
            "unavailable" => Self::Unavailable,
            "busy" => Self::Busy,
            "denied" => Self::Denied,
            "cancelled" => Self::Cancelled,
            "timeout" => Self::Timeout,
            "readOnly" => Self::ReadOnly,
            "draftActive" => Self::DraftActive,
            "saveBlocked" => Self::SaveBlocked,
            "invalidUpload" => Self::InvalidUpload,
            "tooLarge" => Self::TooLarge,
            "unsupportedFormat" => Self::UnsupportedFormat,
            "invalidImage" => Self::InvalidImage,
            "noQrFound" => Self::NoQrFound,
            "notOtpAuth" => Self::NotOtpAuth,
            "unsupportedHotp" => Self::UnsupportedHotp,
            "multipleQrCodes" => Self::MultipleQrCodes,
            "invalidConfig" => Self::InvalidConfig,
            "readbackUncertain" => Self::ReadbackUncertain,
            _ => Self::SaveFailed,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WebTotpMatchLevel {
    Host,
    Site,
    Manual,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WebTotpBindEntry {
    pub entry: String,
    pub group: String,
    pub title: String,
    pub username: String,
    pub match_level: WebTotpMatchLevel,
    pub requires_overwrite_confirm: bool,
    pub requires_cross_site_confirm: bool,
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WebTotpBindPhase {
    PendingConfirm,
    Saving,
    ReadbackUncertain,
    Completed {
        entry: String,
        group: String,
        filled: Option<bool>,
    },
    Failed {
        error: WebTotpBindError,
    },
}

pub struct WebTotpBindView {
    pub bind_id: String,
    pub request_id: String,
    pub session: String,
    pub page_url: String,
    pub top_origin: String,
    pub frame_origin: String,
    pub cross_site_iframe: bool,
    pub issuer: Option<String>,
    pub account: String,
    pub digits: u8,
    pub period: u32,
    pub current_code: Option<Zeroizing<String>>,
    pub valid_until_ms: Option<i64>,
    pub prefill_title: String,
    pub prefill_username: String,
    pub prefill_url: String,
    pub entries: Vec<WebTotpBindEntry>,
    pub phase: WebTotpBindPhase,
}
impl std::fmt::Debug for WebTotpBindView {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("WebTotpBindView").finish_non_exhaustive()
    }
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WebTotpBindTarget {
    Existing {
        entry: String,
    },
    NewLogin {
        title: String,
        username: String,
        url: String,
    },
}
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WebTotpBindConfirm {
    pub bind_id: String,
    pub target: WebTotpBindTarget,
    pub overwrite_confirmed: bool,
    pub cross_site_confirmed: bool,
}

use super::requests::{Context, Lifetime, UnlockLease, valid_id};
use serde::Deserialize;
use std::sync::Arc;

#[derive(Deserialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
pub(crate) enum Input {
    WebTotpBegin {
        request_id: String,
        context: Context,
        page_url: String,
        total_bytes: usize,
        chunk_count: u32,
        mime: String,
    },
    WebTotpChunk {
        request_id: String,
        index: u32,
        data: Zeroizing<String>,
    },
    Unlock {
        request_id: String,
        context: Context,
    },
    Cancel {
        request_id: String,
    },
    WebTotpFillResult {
        request_id: String,
        filled: bool,
    },
}
impl Input {
    pub(crate) fn id(&self) -> &str {
        match self {
            Self::WebTotpBegin { request_id, .. }
            | Self::WebTotpChunk { request_id, .. }
            | Self::Unlock { request_id, .. }
            | Self::Cancel { request_id }
            | Self::WebTotpFillResult { request_id, .. } => request_id,
        }
    }
}

pub(crate) enum Phase {
    Locked {
        lease: Arc<UnlockLease>,
        activating: bool,
        total: usize,
        chunks: u32,
        mime: String,
    },
    Uploading(Upload),
    Decoding,
    PendingConfirm,
    Saving,
    Completed {
        entry: String,
        group: String,
        filled: Option<bool>,
    },
    Failed(WebTotpBindError),
}

pub(crate) struct Capture {
    pub(crate) id: String,
    pub(crate) bind_id: String,
    pub(crate) context: Context,
    pub(crate) page_url: String,
    pub(crate) epoch: u64,
    pub(crate) snapshot: Option<u64>,
    pub(crate) library: String,
    pub(crate) lifetime: Lifetime,
    pub(crate) phase: Phase,
    pub(crate) prepared: Option<crate::totp::qr::DecodedTotp>,
    pub(crate) issuer: Option<String>,
    pub(crate) account: String,
    pub(crate) digits: u8,
    pub(crate) period: u32,
    pub(crate) revocation: Arc<std::sync::atomic::AtomicBool>,
}
impl Capture {
    pub(crate) fn fail(&mut self, error: WebTotpBindError) {
        self.revocation
            .store(false, std::sync::atomic::Ordering::Release);
        self.phase = Phase::Failed(error);
        self.prepared = None;
    }
    pub(crate) fn busy(&self) -> bool {
        !matches!(self.phase, Phase::Completed { .. } | Phase::Failed(_))
    }
    pub(crate) fn visible(&self) -> bool {
        matches!(
            self.phase,
            Phase::PendingConfirm | Phase::Saving | Phase::Completed { .. } | Phase::Failed(_)
        )
    }
    pub(crate) fn web_target(context: &Context, page_url: &str) -> Option<super::matching::Target> {
        if page_url.len() > 2048 || page_url.chars().any(char::is_control) {
            return None;
        }
        let address = crate::url::website_address(page_url).ok()?;
        if address.origin().ascii_serialization() != context.frame_origin {
            return None;
        }
        let valid_document =
            |s: &str| !s.is_empty() && s.len() <= 128 && !s.chars().any(char::is_control);
        if !valid_document(&context.document_id)
            || !valid_document(&context.top_document_id)
            || (context.frame_id == 0
                && (context.document_id != context.top_document_id
                    || context.frame_origin != context.top_origin))
        {
            return None;
        }
        super::matching::Target::new(&context.top_origin, &context.top_origin)?;
        super::matching::Target::new(&context.frame_origin, &context.frame_origin)
    }
}

pub(crate) fn parse(
    input: &[u8],
    owned: Option<&str>,
) -> Option<Result<Input, (String, &'static str)>> {
    #[derive(Deserialize)]
    struct Header {
        #[serde(rename = "type")]
        kind: String,
        #[serde(rename = "requestId")]
        id: String,
    }
    let header = serde_json::from_slice::<Header>(input).ok()?;
    let web = matches!(
        header.kind.as_str(),
        "webTotpBegin" | "webTotpChunk" | "webTotpFillResult"
    );
    if !(web
        || matches!(header.kind.as_str(), "unlock" | "cancel") && owned == Some(header.id.as_str()))
    {
        return None;
    }
    if !valid_id(&header.id) {
        return Some(Err((String::new(), "denied")));
    }
    Some(serde_json::from_slice::<Input>(input).map_err(|_| (header.id, "invalidUpload")))
}

pub(crate) fn decode_error(error: crate::totp::qr::DecodeError) -> WebTotpBindError {
    use crate::totp::qr::DecodeError;
    match error {
        DecodeError::TooLarge => WebTotpBindError::TooLarge,
        DecodeError::UnsupportedFormat => WebTotpBindError::UnsupportedFormat,
        DecodeError::InvalidImage => WebTotpBindError::InvalidImage,
        DecodeError::NoQrFound => WebTotpBindError::NoQrFound,
        DecodeError::NotOtpAuth => WebTotpBindError::NotOtpAuth,
        DecodeError::UnsupportedHotp => WebTotpBindError::UnsupportedHotp,
        DecodeError::MultipleQrCodes => WebTotpBindError::MultipleQrCodes,
        DecodeError::InvalidConfig => WebTotpBindError::InvalidConfig,
    }
}

impl Drop for Capture {
    fn drop(&mut self) {
        self.revocation
            .store(false, std::sync::atomic::Ordering::Release);
    }
}
