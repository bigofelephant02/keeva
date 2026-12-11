//! Bounded browser image upload. Buffers are wiped on every terminal path.
#[cfg(test)]
mod tests {
    use super::*;
    use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
    use std::sync::atomic::{AtomicU64, Ordering};

    #[derive(Default)]
    struct FakeClock(AtomicU64);

    impl crate::Clock for FakeClock {
        fn wall_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
        fn monotonic_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
    }

    #[test]
    fn u_web_02_upload_enforces_declared_bounds_and_strict_encoding() {
        let clock = Arc::new(FakeClock::default());
        for (total, chunks, mime, expected) in [
            (0, 1, "image/png", WebTotpBindError::InvalidUpload),
            (1, 0, "image/png", WebTotpBindError::InvalidUpload),
            (1, 65, "image/png", WebTotpBindError::InvalidUpload),
            (2_097_153, 64, "image/png", WebTotpBindError::TooLarge),
            (1, 1, "image/gif", WebTotpBindError::UnsupportedFormat),
            (32_769, 1, "image/png", WebTotpBindError::InvalidUpload),
        ] {
            assert!(
                Upload::begin(total, chunks, mime, 10, clock.clone()).err() == Some(expected),
                "invalid declaration is rejected"
            );
        }
        let mut largest = Upload::begin(MAX_UPLOAD_BYTES, 64, "image/jpeg", 10, clock.clone())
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
            let mut upload =
                Upload::begin(1, 1, "image/png", 10, clock.clone()).expect("valid declaration");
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
        let clock = Arc::new(FakeClock::default());
        for (index, data, now, expected) in [
            (1, "AQ", 11, WebTotpBindError::InvalidUpload),
            (0, "AQI", 11, WebTotpBindError::InvalidUpload),
            (0, "AQ", 15_010, WebTotpBindError::Timeout),
            (0, "AQ", 9, WebTotpBindError::Timeout),
        ] {
            let mut upload =
                Upload::begin(1, 1, "image/png", 10, clock.clone()).expect("valid declaration");
            assert!(
                upload.chunk(index, data, now).err() == Some(expected),
                "sequence and lifetime are enforced"
            );
            assert!(
                upload.bytes.is_empty() && upload.finished,
                "terminal failure releases all image bytes"
            );
        }
        let mut upload =
            Upload::begin(3, 2, "image/png", 10, clock.clone()).expect("valid declaration");
        assert!(upload.chunk(0, "AQ", 11).is_ok());
        assert!(
            upload.chunk(0, "Ag", 12).is_err(),
            "duplicate chunk terminates upload"
        );
        let mut short =
            Upload::begin(3, 2, "image/png", 10, clock.clone()).expect("valid declaration");
        assert!(short.chunk(0, "AQ", 11).is_ok());
        assert!(
            short.chunk(1, "Ag", 12).is_err(),
            "final total must be exact"
        );
    }

    #[test]
    fn u_web_01_upload_preserves_budget_and_sequence() {
        let clock = Arc::new(FakeClock::default());
        let mut upload = Upload::begin(3, 2, "image/png", 100, clock).expect("valid declaration");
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

    #[test]
    fn u_web_04_upload_expires_on_injected_monotonic_clock_without_wall_advance() {
        let clock = Arc::new(FakeClock(AtomicU64::new(500)));
        let mut upload =
            Upload::begin(3, 2, "image/png", 100, clock.clone()).expect("valid declaration");
        clock.0.fetch_add(UPLOAD_TIMEOUT_MS - 1, Ordering::SeqCst);
        assert!(matches!(upload.chunk(0, "AQ", 101), Ok(None)));
        clock.0.fetch_add(1, Ordering::SeqCst);
        assert_eq!(
            upload.chunk(1, "AgM", 102).err(),
            Some(WebTotpBindError::Timeout)
        );
        assert!(upload.bytes.is_empty() && upload.finished);
    }

    #[test]
    fn u_web_05_parse_and_upload_errors_map_typed_variants_to_exact_wire_codes() {
        let valid_id = URL_SAFE_NO_PAD.encode([7u8; 16]);
        let invalid_json = serde_json::to_vec(&serde_json::json!({
            "type": "webTotpBegin",
            "requestId": valid_id,
            "unexpected": true
        }))
        .unwrap();
        assert!(matches!(
            parse(&invalid_json, None),
            Some(Err((ref id, WebTotpBindError::InvalidUpload))) if id == &valid_id
        ));
        let bad_id_json = serde_json::to_vec(&serde_json::json!({
            "type": "webTotpBegin",
            "requestId": "not-valid-id"
        }))
        .unwrap();
        assert!(matches!(
            parse(&bad_id_json, None),
            Some(Err((ref id, WebTotpBindError::Denied))) if id.is_empty()
        ));
        let unowned_cancel = serde_json::to_vec(&serde_json::json!({
            "type": "cancel",
            "requestId": valid_id
        }))
        .unwrap();
        assert!(parse(&unowned_cancel, None).is_none());

        for (error, code) in [
            (WebTotpBindError::InvalidUpload, "invalidUpload"),
            (WebTotpBindError::TooLarge, "tooLarge"),
            (WebTotpBindError::UnsupportedFormat, "unsupportedFormat"),
            (WebTotpBindError::Unavailable, "unavailable"),
            (WebTotpBindError::Timeout, "timeout"),
            (WebTotpBindError::Denied, "denied"),
        ] {
            assert_eq!(error.code(), code);
        }
    }
}

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use std::sync::Arc;
use zeroize::Zeroizing;

pub(crate) const UPLOAD_TIMEOUT_MS: u64 = super::protocol_constants::UPLOAD_TIMEOUT_MS;
pub(crate) const MAX_UPLOAD_BYTES: usize = super::protocol_constants::MAX_CAPTURE_BYTES;
const MAX_CHUNKS: u32 = super::protocol_constants::MAX_CHUNKS;
const CHUNK_BYTES: usize = super::protocol_constants::CHUNK_BYTES;

pub(crate) struct Upload {
    bytes: Zeroizing<Vec<u8>>,
    total: usize,
    chunks: u32,
    next: u32,
    started: u64,
    monotonic_start: u64,
    clock: Arc<dyn crate::Clock>,
    finished: bool,
}

impl Upload {
    pub(crate) fn begin(
        total: usize,
        chunks: u32,
        mime: &str,
        now: u64,
        clock: Arc<dyn crate::Clock>,
    ) -> Result<Self, WebTotpBindError> {
        if total == 0 || chunks == 0 || chunks > MAX_CHUNKS {
            return Err(WebTotpBindError::InvalidUpload);
        }
        if total > MAX_UPLOAD_BYTES {
            return Err(WebTotpBindError::TooLarge);
        }
        if !matches!(mime, "image/png" | "image/jpeg") {
            return Err(WebTotpBindError::UnsupportedFormat);
        }
        if total > chunks as usize * CHUNK_BYTES || total < chunks as usize {
            return Err(WebTotpBindError::InvalidUpload);
        }
        // The only image allocation has the declared final capacity. No secret
        // image bytes survive a reallocation or an abandoned upload.
        let mut bytes = Zeroizing::new(Vec::new());
        bytes
            .try_reserve_exact(total)
            .map_err(|_| WebTotpBindError::Unavailable)?;
        let monotonic_start = clock.monotonic_ms();
        Ok(Self {
            bytes,
            total,
            chunks,
            next: 0,
            started: now,
            monotonic_start,
            clock,
            finished: false,
        })
    }

    pub(crate) fn deadline(&self) -> u64 {
        self.started.saturating_add(UPLOAD_TIMEOUT_MS)
    }

    pub(crate) fn expired(&self, now: u64) -> bool {
        let monotonic_end = self.monotonic_start.saturating_add(UPLOAD_TIMEOUT_MS);
        !(self.started..self.deadline()).contains(&now)
            || !(self.monotonic_start..monotonic_end).contains(&self.clock.monotonic_ms())
    }

    pub(crate) fn chunk(
        &mut self,
        index: u32,
        data: &str,
        now: u64,
    ) -> Result<Option<Zeroizing<Vec<u8>>>, WebTotpBindError> {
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
    ) -> Result<Option<Zeroizing<Vec<u8>>>, WebTotpBindError> {
        if self.expired(now) {
            return Err(WebTotpBindError::Timeout);
        }
        if self.finished
            || index != self.next
            || index >= self.chunks
            || data.is_empty()
            || data.len() > CHUNK_BYTES.div_ceil(3) * 4
            || data.contains('=')
        {
            return Err(WebTotpBindError::InvalidUpload);
        }
        // Decode to a fixed bounded scratch buffer; strict decoder rejects
        // padding, alternate alphabets and noncanonical trailing bits.
        let mut raw = Zeroizing::new([0u8; CHUNK_BYTES]);
        let count = URL_SAFE_NO_PAD
            .decode_slice(data, &mut *raw)
            .map_err(|_| WebTotpBindError::InvalidUpload)?;
        if count == 0 || count > self.total.saturating_sub(self.bytes.len()) {
            return Err(WebTotpBindError::InvalidUpload);
        }
        self.bytes.extend_from_slice(&raw[..count]);
        self.next += 1;
        if self.next == self.chunks {
            if self.bytes.len() != self.total {
                return Err(WebTotpBindError::InvalidUpload);
            }
            self.finished = true;
            Ok(Some(std::mem::replace(
                &mut self.bytes,
                Zeroizing::new(Vec::new()),
            )))
        } else {
            if self.bytes.len() >= self.total {
                return Err(WebTotpBindError::InvalidUpload);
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
    pub can_save: bool,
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
        if !super::protocol_constants::is_valid_page_url(page_url) {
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
        if context.top_origin != context.frame_origin {
            super::matching::Target::parse_single_origin(&context.top_origin)?;
        }
        Some(super::matching::Target::from_origin_url(address))
    }
}

pub(crate) fn parse(
    input: &[u8],
    owned: Option<&str>,
) -> Option<Result<Input, (String, WebTotpBindError)>> {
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
        return Some(Err((String::new(), WebTotpBindError::Denied)));
    }
    Some(
        serde_json::from_slice::<Input>(input)
            .map_err(|_| (header.id, WebTotpBindError::InvalidUpload)),
    )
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
