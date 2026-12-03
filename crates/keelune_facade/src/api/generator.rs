//! The workbench generator keeps policy and clipboard authorization in Rust.
use super::session::{ReplyView, core};
use keelune_core::generator::{Candidate, Error, LIMITS, Request, Separator};

pub struct GeneratorLimitsView {
    pub min_length: u16,
    pub max_length: u16,
    pub default_length: u16,
    pub min_words: u16,
    pub max_words: u16,
    pub default_words: u16,
    pub max_excluded_chars: u16,
    pub default_classes: u8,
    pub default_exclude_similar: bool,
    pub default_separator: GeneratorSeparatorView,
}

#[derive(Clone, Copy)]
pub enum GeneratorSeparatorView {
    Hyphen,
    Dot,
    Space,
}

impl From<GeneratorSeparatorView> for Separator {
    fn from(value: GeneratorSeparatorView) -> Self {
        match value {
            GeneratorSeparatorView::Hyphen => Self::Hyphen,
            GeneratorSeparatorView::Dot => Self::Dot,
            GeneratorSeparatorView::Space => Self::Space,
        }
    }
}

impl From<Separator> for GeneratorSeparatorView {
    fn from(value: Separator) -> Self {
        match value {
            Separator::Hyphen => Self::Hyphen,
            Separator::Dot => Self::Dot,
            Separator::Space => Self::Space,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GeneratorErrorView {
    InvalidOptions,
    StaleSession,
    CandidateExpired,
    RandomUnavailable,
}

impl From<Error> for GeneratorErrorView {
    fn from(error: Error) -> Self {
        match error {
            Error::InvalidOptions => Self::InvalidOptions,
            Error::StaleSession => Self::StaleSession,
            Error::CandidateExpired => Self::CandidateExpired,
            Error::RandomUnavailable => Self::RandomUnavailable,
        }
    }
}

pub struct GeneratorCandidateView {
    pub id: u64,
    pub value: String,
    pub entropy_bits: u32,
}

impl From<Candidate> for GeneratorCandidateView {
    fn from(candidate: Candidate) -> Self {
        Self {
            id: candidate.id,
            value: candidate.value.as_str().to_owned(),
            entropy_bits: candidate.entropy_bits,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_limits() -> GeneratorLimitsView {
    GeneratorLimitsView {
        min_length: LIMITS.min_length,
        max_length: LIMITS.max_length,
        default_length: LIMITS.default_length,
        min_words: LIMITS.min_words,
        max_words: LIMITS.max_words,
        default_words: LIMITS.default_words,
        max_excluded_chars: LIMITS.max_excluded_chars,
        default_classes: LIMITS.default_classes,
        default_exclude_similar: LIMITS.default_exclude_similar,
        default_separator: LIMITS.default_separator.into(),
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_generate_random(
    session: Option<String>,
    length: u16,
    classes: u8,
    exclude_similar: bool,
    excluded: String,
) -> Result<GeneratorCandidateView, GeneratorErrorView> {
    Ok(core()
        .generator_generate(
            session.as_deref(),
            Request::Random {
                length,
                classes,
                exclude_similar,
                excluded,
            },
        )?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_generate_phrase(
    session: Option<String>,
    words: u16,
    separator: GeneratorSeparatorView,
) -> Result<GeneratorCandidateView, GeneratorErrorView> {
    Ok(core()
        .generator_generate(
            session.as_deref(),
            Request::Phrase {
                words,
                separator: separator.into(),
            },
        )?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_copy(session: Option<String>, id: u64) -> Result<ReplyView, GeneratorErrorView> {
    Ok(core().generator_copy(session.as_deref(), id)?.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_discard(session: Option<String>, id: u64) {
    core().generator_discard(session.as_deref(), id);
}
