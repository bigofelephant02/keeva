use super::*;
use vault_application::password::PasswordEntropy;
struct SystemEntropy;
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
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 1024, || {
            if exclude_similar > 1 {
                return Err(Status::InvalidArgument);
            }
            let value = host(owner)?
                .generate_password(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    vault_domain::PasswordOptions {
                        length,
                        classes,
                        exclude_similar: exclude_similar == 1,
                    },
                    &SystemEntropy,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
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
