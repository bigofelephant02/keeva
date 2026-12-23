//! The workbench generator keeps policy and clipboard authorization in Rust.
use super::session::core;
use super::ui::{CommandResultView, dispatch_reply};
use keeva_core::generator::{
    Candidate, CharacterClass, CharacterClasses, Error, LIMITS, Request, Separator,
};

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
    InvalidExcludedChars,
    EmptyCharacterClass,
    StaleSession,
    CandidateExpired,
    RandomUnavailable,
}

impl From<Error> for GeneratorErrorView {
    fn from(error: Error) -> Self {
        match error {
            Error::InvalidOptions => Self::InvalidOptions,
            Error::InvalidExcludedChars => Self::InvalidExcludedChars,
            Error::EmptyCharacterClass => Self::EmptyCharacterClass,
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CharacterClassView {
    Uppercase,
    Lowercase,
    Digits,
    Symbols,
}

impl From<CharacterClassView> for CharacterClass {
    fn from(value: CharacterClassView) -> Self {
        match value {
            CharacterClassView::Uppercase => Self::Uppercase,
            CharacterClassView::Lowercase => Self::Lowercase,
            CharacterClassView::Digits => Self::Digits,
            CharacterClassView::Symbols => Self::Symbols,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CharacterClassesView {
    pub uppercase: bool,
    pub lowercase: bool,
    pub digits: bool,
    pub symbols: bool,
}

impl From<CharacterClasses> for CharacterClassesView {
    fn from(value: CharacterClasses) -> Self {
        Self {
            uppercase: value.uppercase,
            lowercase: value.lowercase,
            digits: value.digits,
            symbols: value.symbols,
        }
    }
}

impl From<CharacterClassesView> for CharacterClasses {
    fn from(value: CharacterClassesView) -> Self {
        Self {
            uppercase: value.uppercase,
            lowercase: value.lowercase,
            digits: value.digits,
            symbols: value.symbols,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_character_classes_all() -> CharacterClassesView {
    CharacterClasses::ALL.into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_character_classes_from_bits(
    bits: u8,
) -> Result<CharacterClassesView, GeneratorErrorView> {
    Ok(CharacterClasses::from_bits(bits)?.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_character_classes_bits(
    classes: CharacterClassesView,
) -> Result<u8, GeneratorErrorView> {
    Ok(CharacterClasses::from(classes).bits()?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_character_classes_contains(
    classes: CharacterClassesView,
    class: CharacterClassView,
) -> bool {
    CharacterClasses::from(classes).contains(class.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_character_classes_toggle(
    classes: CharacterClassesView,
    class: CharacterClassView,
    selected: bool,
) -> Result<CharacterClassesView, GeneratorErrorView> {
    Ok(CharacterClasses::from(classes)
        .toggle(class.into(), selected)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_character_classes_validate(
    classes: CharacterClassesView,
) -> Result<CharacterClassesView, GeneratorErrorView> {
    Ok(CharacterClasses::from(classes).validate()?.into())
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
pub fn generator_copy(
    session: Option<String>,
    id: u64,
) -> Result<CommandResultView, GeneratorErrorView> {
    Ok(dispatch_reply(
        core().generator_copy(session.as_deref(), id)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn generator_discard(session: Option<String>, id: u64) {
    core().generator_discard(session.as_deref(), id);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn character_classes_operations_delegate_to_core() {
        let all = generator_character_classes_all();
        assert_eq!(generator_character_classes_bits(all), Ok(15));
        assert!(generator_character_classes_contains(
            all,
            CharacterClassView::Symbols
        ));
        let reduced =
            generator_character_classes_toggle(all, CharacterClassView::Symbols, false).unwrap();
        assert_eq!(generator_character_classes_bits(reduced), Ok(7));
        assert_eq!(generator_character_classes_from_bits(7), Ok(reduced));
        assert_eq!(
            generator_character_classes_from_bits(0),
            Err(GeneratorErrorView::InvalidOptions)
        );
        let one = generator_character_classes_from_bits(1).unwrap();
        assert_eq!(
            generator_character_classes_toggle(one, CharacterClassView::Uppercase, false),
            Err(GeneratorErrorView::InvalidOptions)
        );
        assert_eq!(
            generator_character_classes_validate(CharacterClassesView {
                uppercase: false,
                lowercase: false,
                digits: false,
                symbols: false,
            }),
            Err(GeneratorErrorView::InvalidOptions)
        );
    }

    #[test]
    fn generator_error_view_preserves_excluded_and_empty_class_errors() {
        assert_eq!(
            GeneratorErrorView::from(Error::InvalidExcludedChars),
            GeneratorErrorView::InvalidExcludedChars
        );
        assert_eq!(
            GeneratorErrorView::from(Error::EmptyCharacterClass),
            GeneratorErrorView::EmptyCharacterClass
        );
    }
}
