//! Ephemeral, session-bound password generation.
use super::{Core, Reply, State, Token, Unlocked};
use std::sync::OnceLock;
use zeroize::Zeroizing;

const RANDOM_BUFFER_BYTES: usize = 64;
const WORD_COUNT: usize = 7776;
// Electronic Frontier Foundation's 2016 long word list, used unmodified under CC BY 4.0.
// https://creativecommons.org/licenses/by/4.0/
// https://www.eff.org/deeplinks/2016/07/new-wordlists-random-passphrases
const WORD_LIST: &str = include_str!("../../resources/eff_large_wordlist_2016.txt");
const AMBIGUOUS: &[u8] = b"IlOo01";
const ALPHABETS: [(&[u8], u8); 4] = [
    (b"ABCDEFGHIJKLMNOPQRSTUVWXYZ", 1),
    (b"abcdefghijklmnopqrstuvwxyz", 2),
    (b"0123456789", 4),
    (b"!@#$%^&*()-_=+[]{}:,.?", 8),
];
const ALL_CLASSES: u8 = 0b1111;

pub struct Limits {
    pub min_length: u16,
    pub max_length: u16,
    pub default_length: u16,
    pub min_words: u16,
    pub max_words: u16,
    pub default_words: u16,
    pub max_excluded_chars: u16,
    pub default_classes: u8,
    pub default_exclude_similar: bool,
    pub default_separator: Separator,
}

pub const LIMITS: Limits = Limits {
    min_length: 8,
    max_length: 128,
    default_length: 24,
    min_words: 6,
    max_words: 12,
    default_words: 6,
    max_excluded_chars: 96,
    default_classes: ALL_CLASSES,
    default_exclude_similar: true,
    default_separator: Separator::Hyphen,
};

#[derive(Clone, Copy)]
pub enum Separator {
    Hyphen,
    Dot,
    Space,
}

impl Separator {
    fn as_char(self) -> char {
        match self {
            Self::Hyphen => '-',
            Self::Dot => '.',
            Self::Space => ' ',
        }
    }
}

pub enum Request {
    Random {
        length: u16,
        classes: u8,
        exclude_similar: bool,
        excluded: String,
    },
    Phrase {
        words: u16,
        separator: Separator,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    InvalidOptions,
    StaleSession,
    CandidateExpired,
    RandomUnavailable,
}

#[derive(Clone)]
pub struct Candidate {
    pub id: Token,
    pub value: Zeroizing<String>,
    pub entropy_bits: u32,
}

struct Entropy {
    bytes: Zeroizing<[u8; RANDOM_BUFFER_BYTES]>,
    cursor: usize,
}

impl Entropy {
    fn new() -> Self {
        Self {
            bytes: Zeroizing::new([0; RANDOM_BUFFER_BYTES]),
            cursor: RANDOM_BUFFER_BYTES,
        }
    }

    fn index(&mut self, count: usize) -> Result<usize, Error> {
        debug_assert!((1..=65536).contains(&count));
        let limit = 65536 - 65536 % count;
        for _ in 0..128 {
            if self.cursor == RANDOM_BUFFER_BYTES {
                getrandom::fill(self.bytes.as_mut()).map_err(|_| Error::RandomUnavailable)?;
                self.cursor = 0;
            }
            let index = usize::from(u16::from_be_bytes([
                self.bytes[self.cursor],
                self.bytes[self.cursor + 1],
            ]));
            self.cursor += 2;
            if index < limit {
                return Ok(index % count);
            }
        }
        Err(Error::RandomUnavailable)
    }
}

fn words() -> &'static [&'static str] {
    static WORDS: OnceLock<Box<[&str]>> = OnceLock::new();
    WORDS.get_or_init(|| {
        WORD_LIST
            .lines()
            .filter_map(|line| line.split_once('\t').map(|(_, word)| word))
            .collect()
    })
}

fn phrase(count: u16, separator: Separator) -> Result<(Zeroizing<String>, u32), Error> {
    if !(LIMITS.min_words..=LIMITS.max_words).contains(&count) {
        return Err(Error::InvalidOptions);
    }
    let words = words();
    if words.len() != WORD_COUNT {
        return Err(Error::RandomUnavailable);
    }
    let mut entropy = Entropy::new();
    let mut phrase = Zeroizing::new(String::with_capacity(usize::from(count) * 10));
    for position in 0..count {
        if position > 0 {
            phrase.push(separator.as_char());
        }
        phrase.push_str(words[entropy.index(WORD_COUNT)?]);
    }
    let entropy_bits = (f64::from(count) * (WORD_COUNT as f64).log2()).floor() as u32;
    Ok((phrase, entropy_bits))
}

fn random(
    length: u16,
    classes: u8,
    exclude_similar: bool,
    excluded: &str,
) -> Result<(Zeroizing<String>, u32), Error> {
    if !(LIMITS.min_length..=LIMITS.max_length).contains(&length)
        || classes == 0
        || classes & !ALL_CLASSES != 0
        || excluded.len() > usize::from(LIMITS.max_excluded_chars)
        || !excluded
            .as_bytes()
            .iter()
            .all(|b| (0x20..=0x7e).contains(b))
    {
        return Err(Error::InvalidOptions);
    }
    let sets: Vec<Vec<u8>> = ALPHABETS
        .iter()
        .filter(|(_, bit)| classes & bit != 0)
        .map(|(alphabet, _)| {
            alphabet
                .iter()
                .copied()
                .filter(|b| {
                    !(excluded.as_bytes().contains(b) || (exclude_similar && AMBIGUOUS.contains(b)))
                })
                .collect()
        })
        .collect();
    if sets.iter().any(Vec::is_empty) {
        return Err(Error::InvalidOptions);
    }

    let mut entropy = Entropy::new();
    let length = usize::from(length);
    let pool: Vec<u8> = sets.iter().flatten().copied().collect();
    let mut secret = Zeroizing::new(Vec::with_capacity(length));
    // Sample one value from each selected class before filling and shuffling.
    // For any fixed shuffle, the maximum probability of one output is bounded
    // by the product of the independent draw probabilities. Mixing shuffles
    // preserves that bound.
    for set in &sets {
        secret.push(set[entropy.index(set.len())?]);
    }
    while secret.len() < length {
        secret.push(pool[entropy.index(pool.len())?]);
    }
    for index in (1..length).rev() {
        secret.swap(index, entropy.index(index + 1)?);
    }
    let bits = (length - sets.len()) as f64 * (pool.len() as f64).log2()
        + sets
            .iter()
            .map(|set| (set.len() as f64).log2())
            .sum::<f64>();
    let value = Zeroizing::new(secret.iter().map(|b| char::from(*b)).collect());
    Ok((value, (bits - 1e-9).max(0.0).floor() as u32))
}

fn active<'a>(state: &'a mut State, session: &str) -> Result<&'a mut Unlocked, Error> {
    state
        .unlocked
        .as_mut()
        .filter(|unlocked| unlocked.workspace == session)
        .ok_or(Error::StaleSession)
}

impl Core {
    pub fn generator_generate(&self, session: &str, request: Request) -> Result<Candidate, Error> {
        self.with(|state| {
            active(state, session)?.generator = None;
            let (value, entropy_bits) = match request {
                Request::Random {
                    length,
                    classes,
                    exclude_similar,
                    excluded,
                } => random(length, classes, exclude_similar, &excluded)?,
                Request::Phrase { words, separator } => phrase(words, separator)?,
            };
            let candidate = Candidate {
                id: state.token(),
                value,
                entropy_bits,
            };
            active(state, session)?.generator = Some(candidate.clone());
            Ok(candidate)
        })
    }

    pub fn generator_copy(&self, session: &str, id: Token) -> Result<Reply, Error> {
        self.with(|state| {
            let value = active(state, session)?
                .generator
                .as_ref()
                .filter(|candidate| candidate.id == id)
                .ok_or(Error::CandidateExpired)?
                .value
                .clone();
            state.copy_text(value).map_err(|_| Error::StaleSession)
        })
    }

    pub fn generator_discard(&self, session: &str, id: Token) {
        self.with(|state| {
            if let Ok(unlocked) = active(state, session)
                && unlocked
                    .generator
                    .as_ref()
                    .is_some_and(|candidate| candidate.id == id)
            {
                unlocked.generator = None;
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::{
        super::{Effect, tests::unlocked},
        Error, Request, Separator,
    };

    fn default_random() -> Request {
        Request::Random {
            length: 24,
            classes: 15,
            exclude_similar: true,
            excluded: "@#/".into(),
        }
    }

    #[test]
    fn random_enforces_each_class_and_exclusions() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        for _ in 0..20 {
            let candidate = core.generator_generate(&session, default_random()).unwrap();
            let value = candidate.value.as_bytes();
            assert_eq!(value.len(), 24);
            assert!(value.iter().any(u8::is_ascii_uppercase));
            assert!(value.iter().any(u8::is_ascii_lowercase));
            assert!(value.iter().any(u8::is_ascii_digit));
            assert!(value.iter().any(u8::is_ascii_punctuation));
            assert!(!value.iter().any(|c| b"@#/IlOo01".contains(c)));
        }
    }

    #[test]
    fn excluded_classes_and_invalid_lengths_revoke_old_candidate() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        let first = core
            .generator_generate(&session, default_random())
            .unwrap()
            .id;
        for (length, classes, excluded) in [
            (8, 0, ""),
            (7, 15, ""),
            (129, 15, ""),
            (8, 16, ""),
            (8, 4, "0123456789"),
            (8, 15, "密码"),
        ] {
            let request = Request::Random {
                length,
                classes,
                exclude_similar: true,
                excluded: excluded.into(),
            };
            assert_eq!(
                core.generator_generate(&session, request).err(),
                Some(Error::InvalidOptions)
            );
        }
        assert_eq!(
            core.generator_copy(&session, first).err(),
            Some(Error::CandidateExpired)
        );
    }

    #[test]
    fn phrase_keeps_word_count_separator_and_entropy_floor() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        for (words, separator, delimiter, bits) in [
            (6, Separator::Hyphen, '-', 77),
            (9, Separator::Dot, '.', 116),
            (12, Separator::Space, ' ', 155),
        ] {
            let candidate = core
                .generator_generate(&session, Request::Phrase { words, separator })
                .unwrap();
            assert_eq!(candidate.value.split(delimiter).count(), usize::from(words));
            assert!(
                candidate
                    .value
                    .split(delimiter)
                    .all(|word| { super::words().contains(&word) })
            );
            assert_eq!(candidate.entropy_bits, bits);
        }
    }

    #[test]
    fn copy_uses_one_time_clipboard_handoff_and_revokes_on_lock() {
        let core = unlocked(0);
        let session = core.workspace_start(0).unwrap().session;
        let first = core.generator_generate(&session, default_random()).unwrap();
        let current = core.generator_generate(&session, default_random()).unwrap();
        assert_ne!(first.id, current.id);
        assert_eq!(
            core.generator_copy(&session, first.id).err(),
            Some(Error::CandidateExpired)
        );
        core.generator_discard(&session, first.id);
        let copy_token = |id| {
            let reply = core.generator_copy(&session, id).unwrap();
            match reply.effects.last() {
                Some(Effect::ClipboardWrite { token }) => *token,
                _ => panic!("expected clipboard write"),
            }
        };
        let token = copy_token(current.id);
        let claimed = core.claim_clipboard(token).unwrap();
        assert!(claimed.as_str() == current.value.as_str());
        assert!(core.claim_clipboard(token).is_none());
        let token = copy_token(current.id);
        core.lock();
        assert!(core.claim_clipboard(token).is_none());
        assert_eq!(
            core.generator_copy(&session, current.id).err(),
            Some(Error::StaleSession)
        );
        assert_eq!(
            core.generator_generate(&session, default_random()).err(),
            Some(Error::StaleSession)
        );
    }
}
