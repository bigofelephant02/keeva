//! Session-bound password generation. Cryptographic entropy is a trusted port;
//! production adapters must fail closed rather than substitute another source.
use crate::{CoreHost, SessionToken};
use std::sync::OnceLock;
use vault_domain::{CoreError, FieldValue, PasswordOptions};
use zeroize::{Zeroize, Zeroizing};

const EFF_WORDLIST: &str = include_str!("../resources/eff_large_wordlist_2016.txt");
const EFF_WORDS: usize = 7776;
static WORDS: OnceLock<Box<[&str]>> = OnceLock::new();

fn words() -> &'static [&'static str] {
    WORDS.get_or_init(|| {
        EFF_WORDLIST
            .lines()
            .map(|line| line.split_once('\t').expect("fixed EFF wordlist format").1)
            .collect()
    })
}
pub trait PasswordEntropy: Send + Sync {
    fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError>;
}
struct Entropy<'a> {
    source: &'a dyn PasswordEntropy,
    buffer: Zeroizing<[u8; 64]>,
    cursor: usize,
    read: usize,
}
impl Entropy<'_> {
    fn byte(&mut self) -> Result<u8, CoreError> {
        if self.cursor == 64 {
            if self.read >= 65536 {
                return Err(CoreError::Internal);
            }
            self.source.fill(self.buffer.as_mut())?;
            self.read += 64;
            self.cursor = 0;
        }
        let byte = self.buffer[self.cursor];
        self.cursor += 1;
        Ok(byte)
    }
}
fn index(byte: u8, count: usize) -> Option<usize> {
    let byte = usize::from(byte);
    (byte < 256 - 256 % count).then_some(byte % count)
}

fn phrase_index(entropy: &mut Entropy<'_>) -> Result<usize, CoreError> {
    const LIMIT: usize = 65536 - 65536 % EFF_WORDS;
    loop {
        let sample = usize::from(entropy.byte()?) * 256 + usize::from(entropy.byte()?);
        if sample < LIMIT {
            return Ok(sample % EFF_WORDS);
        }
    }
}

pub fn generate_phrase(word_count: u32, source: &dyn PasswordEntropy) -> Result<String, CoreError> {
    generate_phrase_separated(word_count, " ", source)
}

pub fn generate_phrase_separated(
    word_count: u32,
    separator: &str,
    source: &dyn PasswordEntropy,
) -> Result<String, CoreError> {
    if !matches!(separator, "-" | "." | " ") {
        return Err(CoreError::InvalidArgument);
    }
    phrase_entropy_floor(word_count)?;
    let wordlist = words();
    if wordlist.len() != EFF_WORDS {
        return Err(CoreError::Internal);
    }
    let mut entropy = Entropy {
        source,
        buffer: Zeroizing::new([0; 64]),
        cursor: 64,
        read: 0,
    };
    let mut phrase = Zeroizing::new(String::with_capacity(word_count as usize * 10));
    for position in 0..word_count {
        if position != 0 {
            phrase.push_str(separator);
        }
        phrase.push_str(wordlist[phrase_index(&mut entropy)?]);
    }
    Ok(std::mem::take(&mut *phrase))
}
pub const MIN_PASSWORD_LENGTH: u32 = 8;
pub const MAX_PASSWORD_LENGTH: u32 = 128;
pub const MIN_PASSPHRASE_WORDS: u32 = 6;
pub const MAX_PASSPHRASE_WORDS: u32 = 12;
pub const MAX_PASSWORD_EXCLUSIONS: u32 = 96;

pub fn phrase_entropy_floor(word_count: u32) -> Result<u32, CoreError> {
    if !(MIN_PASSPHRASE_WORDS..=MAX_PASSPHRASE_WORDS).contains(&word_count) {
        return Err(CoreError::InvalidArgument);
    }
    Ok((f64::from(word_count) * (EFF_WORDS as f64).log2()).floor() as u32)
}

pub fn valid_password_exclusions(excluded: &str) -> bool {
    excluded.len() <= MAX_PASSWORD_EXCLUSIONS as usize
        && excluded.bytes().all(|byte| (0x20..=0x7e).contains(&byte))
}

fn alphabet(options: PasswordOptions, excluded: &str) -> Result<Vec<(u8, u32)>, CoreError> {
    if !(MIN_PASSWORD_LENGTH..=MAX_PASSWORD_LENGTH).contains(&options.length)
        || options.classes == 0
        || options.classes & !15 != 0
    {
        return Err(CoreError::InvalidArgument);
    }
    if !valid_password_exclusions(excluded) {
        return Err(CoreError::InvalidArgument);
    }
    let mut alphabet = Vec::with_capacity(96);
    let mut available = 0;
    for (class, bytes) in [
        (1, b"ABCDEFGHIJKLMNOPQRSTUVWXYZ".as_slice()),
        (2, b"abcdefghijklmnopqrstuvwxyz".as_slice()),
        (4, b"0123456789".as_slice()),
        (8, b"!@#$%^&*()-_=+[]{}:;,.?/".as_slice()),
    ] {
        if options.classes & class == 0 {
            continue;
        }
        for &byte in bytes {
            if (options.exclude_similar && b"IlOo01".contains(&byte))
                || excluded.as_bytes().contains(&byte)
            {
                continue;
            }
            alphabet.push((byte, class));
            available |= class;
        }
    }
    if available != options.classes {
        return Err(CoreError::InvalidArgument);
    }
    Ok(alphabet)
}

/// A conservative lower bound for uniform strings conditioned on every
/// selected class appearing. Fix one position per class, then allow every
/// remaining position to draw from the whole filtered alphabet.
pub fn random_entropy_floor(options: PasswordOptions, excluded: &str) -> Result<u32, CoreError> {
    let alphabet = alphabet(options, excluded)?;
    let mut class_sizes = [0usize; 4];
    for (_, class) in &alphabet {
        class_sizes[class.trailing_zeros() as usize] += 1;
    }
    let selected = class_sizes.iter().filter(|size| **size > 0);
    let class_count = selected.clone().count();
    let bits = f64::from(options.length - class_count as u32) * (alphabet.len() as f64).log2()
        + selected.map(|size| (*size as f64).log2()).sum::<f64>();
    // Leave a tiny margin so floating-point rounding never raises the claim.
    Ok((bits - 1e-9).max(0.0).floor() as u32)
}

pub fn generate(
    options: PasswordOptions,
    excluded: &str,
    source: &dyn PasswordEntropy,
) -> Result<String, CoreError> {
    let alphabet = alphabet(options, excluded)?;
    let mut entropy = Entropy {
        source,
        buffer: Zeroizing::new([0; 64]),
        cursor: 64,
        read: 0,
    };
    let mut candidate = Zeroizing::new(Vec::with_capacity(options.length as usize));
    // Whole-candidate rejection gives a uniform distribution conditioned on
    // every selected class appearing, rather than biasing forced positions.
    for _ in 0..128 {
        candidate.zeroize();
        let mut seen = 0;
        while candidate.len() < options.length as usize {
            if let Some(index) = index(entropy.byte()?, alphabet.len()) {
                let (byte, class) = alphabet[index];
                candidate.push(byte);
                seen |= class;
            }
        }
        if seen == options.classes {
            return String::from_utf8(std::mem::take(&mut *candidate))
                .map_err(|_| CoreError::Internal);
        }
    }
    Err(CoreError::Internal)
}
impl CoreHost {
    pub fn generate_password_phrase(
        &self,
        token: SessionToken,
        word_count: u32,
        entropy: &dyn PasswordEntropy,
    ) -> Result<FieldValue, CoreError> {
        self.query_document(token, |_, revision| {
            Ok(FieldValue {
                epoch: token.epoch,
                revision,
                value: generate_phrase(word_count, entropy)?,
            })
        })
    }
    pub fn generate_password(
        &self,
        token: SessionToken,
        options: PasswordOptions,
        entropy: &dyn PasswordEntropy,
    ) -> Result<FieldValue, CoreError> {
        self.generate_password_excluding(token, options, "", entropy)
    }

    pub fn generate_password_excluding(
        &self,
        token: SessionToken,
        options: PasswordOptions,
        excluded: &str,
        entropy: &dyn PasswordEntropy,
    ) -> Result<FieldValue, CoreError> {
        self.query_document(token, |_, revision| {
            Ok(FieldValue {
                epoch: token.epoch,
                revision,
                value: generate(options, excluded, entropy)?,
            })
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{VaultCodec, VaultDocument};
    use std::sync::{
        Arc, Barrier, Mutex,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    };
    use std::time::Duration;
    struct Document;
    impl VaultDocument for Document {
        fn page(
            &self,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
    }
    struct Codec;
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document))
        }
    }
    struct Random(Mutex<u64>);
    impl PasswordEntropy for Random {
        fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
            let mut state = self.0.lock().unwrap();
            for byte in bytes {
                *state ^= *state << 13;
                *state ^= *state >> 7;
                *state ^= *state << 17;
                *byte = *state as u8;
            }
            Ok(())
        }
    }
    fn options(classes: u32) -> PasswordOptions {
        PasswordOptions {
            length: 24,
            classes,
            exclude_similar: true,
        }
    }
    #[test]
    fn every_byte_rejection_mapping_is_uniform_for_every_supported_alphabet_size() {
        for size in 1..=96 {
            let mut bins = vec![0; size];
            for byte in 0..=255 {
                if let Some(index) = index(byte, size) {
                    bins[index] += 1;
                }
            }
            assert!(bins.iter().all(|count| *count == 256 / size));
        }
    }
    #[test]
    fn all_policies_respect_length_allowed_characters_and_each_requested_class() {
        let entropy = Random(Mutex::new(0x19d28a347));
        for classes in 1..=15 {
            for length in [8, 24, 128] {
                for exclude_similar in [false, true] {
                    let value = generate(
                        PasswordOptions {
                            length,
                            classes,
                            exclude_similar,
                        },
                        "",
                        &entropy,
                    )
                    .unwrap();
                    assert_eq!(value.len(), length as usize);
                    let mut seen = 0;
                    for byte in value.bytes() {
                        let class = if byte.is_ascii_uppercase() {
                            1
                        } else if byte.is_ascii_lowercase() {
                            2
                        } else if byte.is_ascii_digit() {
                            4
                        } else {
                            8
                        };
                        assert!(class & classes != 0);
                        if exclude_similar {
                            assert!(!b"IlOo01".contains(&byte));
                        }
                        seen |= class;
                    }
                    assert_eq!(seen, classes);
                    // Treat even deterministic test output as a secret owner.
                    let mut value = value;
                    value.zeroize();
                }
            }
        }
    }
    #[test]
    fn specified_exclusions_filter_without_biasing_or_leaking_invalid_policies() {
        let entropy = Random(Mutex::new(0x19d28a347));
        let mut value = generate(options(15), "Zz9@", &entropy).unwrap();
        assert_eq!(value.len(), 24);
        assert!(value.bytes().all(|byte| !b"Zz9@".contains(&byte)));
        value.zeroize();

        let entropy = Constant {
            calls: AtomicUsize::new(0),
            value: 0,
            fail: false,
        };
        let too_long = "x".repeat(97);
        for excluded in ["0123456789", "é", "\n", too_long.as_str()] {
            assert!(generate(options(4), excluded, &entropy).is_err());
        }
        assert_eq!(entropy.calls.load(Ordering::SeqCst), 0);
    }
    #[test]
    fn fixed_eff_wordlist_and_phrase_sampling_contract() {
        use sha2::{Digest, Sha256};
        let checksum = Sha256::digest(EFF_WORDLIST.as_bytes())
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect::<String>();
        assert_eq!(
            checksum,
            "addd35536511597a02fa0a9ff1e5284677b8883b83e986e43f15a3db996b903e"
        );
        let list = words();
        assert_eq!(list.len(), 7776);
        assert_eq!(list[0], "abacus");
        assert_eq!(list[7775], "zoom");
        let mut unique = std::collections::HashSet::new();
        for (position, line) in EFF_WORDLIST.lines().enumerate() {
            let (dice, word) = line.split_once('\t').unwrap();
            let mut n = position;
            let mut expected = [b'1'; 5];
            for digit in expected.iter_mut().rev() {
                *digit += (n % 6) as u8;
                n /= 6;
            }
            assert_eq!(dice.as_bytes(), expected);
            assert_eq!(word, list[position]);
            assert!(word.is_ascii() && !word.contains(' '));
            assert!(unique.insert(word));
        }
        let mut bins = vec![0u8; EFF_WORDS];
        for sample in 0..(65536 - 65536 % EFF_WORDS) {
            bins[sample % EFF_WORDS] += 1;
        }
        assert!(bins.iter().all(|count| *count == 8));
    }
    #[test]
    fn phrase_policy_selects_independent_words_and_rejects_before_entropy() {
        let random = Random(Mutex::new(0x19d28a347));
        for count in [6, 12] {
            let mut phrase = generate_phrase(count, &random).unwrap();
            let parts: Vec<_> = phrase.split(' ').collect();
            assert_eq!(parts.len(), count as usize);
            assert!(parts.iter().all(|word| words().contains(word)));
            phrase.zeroize();
        }
        let entropy = Constant {
            calls: AtomicUsize::new(0),
            value: 0,
            fail: false,
        };
        for count in [0, 5, 13, u32::MAX] {
            assert!(generate_phrase(count, &entropy).is_err());
        }
        assert_eq!(entropy.calls.load(Ordering::SeqCst), 0);
        let rejection = Constant {
            calls: AtomicUsize::new(0),
            value: 255,
            fail: false,
        };
        assert!(generate_phrase(6, &rejection).is_err());
        assert_eq!(rejection.calls.load(Ordering::SeqCst), 65536);
    }
    #[test]
    fn entropy_hint_uses_filtered_alphabet_and_word_count() {
        assert_eq!(phrase_entropy_floor(6), Ok(77));
        assert_eq!(phrase_entropy_floor(12), Ok(155));
        assert!(phrase_entropy_floor(5).is_err());
        let digits = PasswordOptions {
            length: 8,
            classes: 4,
            exclude_similar: false,
        };
        assert_eq!(random_entropy_floor(digits, "01234567"), Ok(7));
        assert_eq!(random_entropy_floor(digits, "012345678"), Ok(0));
        assert!(random_entropy_floor(digits, "0123456789").is_err());
        let longer = PasswordOptions {
            length: 24,
            ..digits
        };
        assert!(
            random_entropy_floor(longer, "").unwrap() > random_entropy_floor(digits, "").unwrap()
        );
    }
    struct Constant {
        calls: AtomicUsize,
        value: u8,
        fail: bool,
    }
    impl PasswordEntropy for Constant {
        fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
            self.calls.fetch_add(bytes.len(), Ordering::SeqCst);
            if self.fail {
                return Err(CoreError::Internal);
            }
            bytes.fill(self.value);
            Ok(())
        }
    }
    #[test]
    fn invalid_policy_never_reads_entropy_and_rejection_and_entropy_failure_are_bounded() {
        let entropy = Constant {
            calls: AtomicUsize::new(0),
            value: 255,
            fail: false,
        };
        for (length, classes) in [(0, 15), (7, 15), (129, 15), (24, 0), (24, 16)] {
            assert!(
                generate(
                    PasswordOptions {
                        length,
                        classes,
                        exclude_similar: false
                    },
                    "",
                    &entropy
                )
                .is_err()
            );
        }
        assert_eq!(entropy.calls.load(Ordering::SeqCst), 0);
        assert!(generate(options(1), "", &entropy).is_err());
        assert_eq!(entropy.calls.load(Ordering::SeqCst), 65536);
        let incomplete = Constant {
            calls: AtomicUsize::new(0),
            value: 0,
            fail: false,
        };
        assert!(generate(options(15), "", &incomplete).is_err());
        assert!(incomplete.calls.load(Ordering::SeqCst) <= 65536);
        let failed = Constant {
            calls: AtomicUsize::new(0),
            value: 0,
            fail: true,
        };
        assert!(generate(options(15), "", &failed).is_err());
        assert_eq!(failed.calls.load(Ordering::SeqCst), 64);
    }
    struct Blocking {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
    }
    impl PasswordEntropy for Blocking {
        fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
            self.entered.wait();
            self.resume.wait();
            bytes.fill(0);
            Ok(())
        }
    }
    #[test]
    fn generation_cannot_block_lock_shutdown_or_deliver_a_revoked_secret() {
        for action in 0..3 {
            let host = Arc::new(CoreHost::default());
            let token = host
                .unlock(&Codec, b"synthetic only", "synthetic only")
                .unwrap();
            let entered = Arc::new(Barrier::new(2));
            let resume = Arc::new(Barrier::new(2));
            let entropy = Blocking {
                entered: entered.clone(),
                resume: resume.clone(),
            };
            let querying = host.clone();
            let worker = std::thread::spawn(move || {
                querying
                    .generate_password(token, options(1), &entropy)
                    .err()
            });
            entered.wait();
            let locking = host.clone();
            let (sender, receiver) = mpsc::channel();
            let lock = std::thread::spawn(move || {
                let result = match action {
                    0 => locking.lock(token.handle).map(|_| ()),
                    1 => locking.lock_all(),
                    _ => {
                        locking.shutdown();
                        Ok(())
                    }
                };
                let _ = sender.send(result);
            });
            let completed = receiver.recv_timeout(Duration::from_secs(2));
            resume.wait();
            lock.join().unwrap();
            assert!(completed.unwrap().is_ok());
            assert!(worker.join().unwrap().is_some());
        }
    }
}
