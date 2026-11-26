use super::*;
use vault_application::password::{PasswordEntropy, phrase_entropy_floor, random_entropy_floor};

pub(super) struct SystemEntropy;
impl PasswordEntropy for SystemEntropy {
    fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
        getrandom::fill(bytes).map_err(|_| CoreError::Internal)
    }
}
/// # Safety
/// Same secret-output ownership and failure-zero-length contract as entry_field.
/// Each call creates a fresh value, including a size probe. No model is changed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_password_generate(
    owner: u64,
    token: KlSessionToken,
    length: u32,
    classes: u32,
    exclude_similar: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    unsafe {
        kl_password_generate_ex(
            owner,
            token,
            length,
            classes,
            exclude_similar,
            std::ptr::null(),
            0,
            buffer,
            capacity,
            out_len,
        )
    }
}

/// # Safety
/// excluded must be a readable UTF-8 range when nonempty; all other output
/// ownership and revocation rules match kl_password_generate.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_password_generate_ex(
    owner: u64,
    token: KlSessionToken,
    length: u32,
    classes: u32,
    exclude_similar: u32,
    excluded: *const u8,
    excluded_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 1024, || {
            if exclude_similar > 1 {
                return Err(Status::InvalidArgument);
            }
            let excluded = std::str::from_utf8(bytes(excluded, excluded_len, 96)?)
                .map_err(|_| Status::InvalidArgument)?;
            let options = vault_domain::PasswordOptions {
                length,
                classes,
                exclude_similar: exclude_similar == 1,
            };
            let entropy_bits = random_entropy_floor(options, excluded).map_err(Status::from)?;
            let value = host(owner)?
                .generate_password_excluding(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    options,
                    excluded,
                    &SystemEntropy,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&serde_json::json!({
                "epoch": value.epoch,
                "revision": value.revision,
                "value": value.value,
                "entropyBits": entropy_bits,
            }))
            .map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// Same secret-output ownership and failure-zero-length contract as
/// kl_password_generate. Every call creates a fresh ephemeral phrase.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_password_phrase_generate(
    owner: u64,
    token: KlSessionToken,
    word_count: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 1024, || {
            let entropy_bits = phrase_entropy_floor(word_count).map_err(Status::from)?;
            let value = host(owner)?
                .generate_password_phrase(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    word_count,
                    &SystemEntropy,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&serde_json::json!({
                "epoch": value.epoch,
                "revision": value.revision,
                "value": value.value,
                "entropyBits": entropy_bits,
            }))
            .map_err(|_| Status::Internal)
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn generator_refuses_bad_outputs_and_handles_without_emitting_secret_bytes() {
        let _gate = ABI_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
        unsafe {
            let mut buffer = [0xA5u8; 1024];
            let mut length = 99;
            assert_eq!(
                kl_password_generate(
                    0,
                    KlSessionToken::default(),
                    24,
                    15,
                    1,
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length
                ),
                2
            );
            assert_eq!(length, 0);
            length = 99;
            assert_eq!(
                kl_password_phrase_generate(
                    0,
                    KlSessionToken::default(),
                    6,
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length,
                ),
                2
            );
            assert_eq!(length, 0);
            length = 99;
            assert_eq!(
                kl_password_generate_ex(
                    0,
                    KlSessionToken::default(),
                    24,
                    15,
                    1,
                    std::ptr::null(),
                    1,
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length,
                ),
                1
            );
            assert_eq!(length, 0);
            let invalid_utf8 = [0xff];
            length = 99;
            assert_eq!(
                kl_password_generate_ex(
                    0,
                    KlSessionToken::default(),
                    24,
                    15,
                    1,
                    invalid_utf8.as_ptr(),
                    invalid_utf8.len(),
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length,
                ),
                1
            );
            assert_eq!(length, 0);
            assert!(buffer.iter().all(|b| *b == 0xA5));
            assert_eq!(
                kl_password_generate(
                    0,
                    KlSessionToken::default(),
                    24,
                    15,
                    1,
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    std::ptr::null_mut()
                ),
                1
            );
            length = 99;
            assert_eq!(
                kl_password_generate(
                    0,
                    KlSessionToken::default(),
                    24,
                    15,
                    1,
                    std::ptr::null_mut(),
                    1,
                    &mut length
                ),
                1
            );
            assert_eq!(length, 0);
        }
    }
}
