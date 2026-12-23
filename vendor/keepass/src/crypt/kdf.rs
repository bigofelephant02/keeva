use std::convert::{TryFrom, TryInto};

use aes::Aes256;
use cipher::{BlockCipherEncrypt, KeyInit};
use hybrid_array::Array as GenericArray;
use zeroize::{Zeroize, Zeroizing};

use super::CryptographyError;

pub(crate) trait Kdf {
    fn transform_key(
        &self,
        composite_key: &[u8; 32],
    ) -> Result<Zeroizing<[u8; 32]>, CryptographyError>;
}

pub struct AesKdf {
    pub seed: Vec<u8>,
    pub rounds: u64,
}

impl Kdf for AesKdf {
    #[allow(clippy::indexing_slicing)] // Slicing is safe because composite_key is always 32 bytes
    fn transform_key(
        &self,
        composite_key: &[u8; 32],
    ) -> Result<Zeroizing<[u8; 32]>, CryptographyError> {
        let seed_arr: Zeroizing<[u8; 32]> = Zeroizing::new(
            self.seed
                .as_slice()
                .try_into()
                .map_err(|_| CryptographyError::InvalidLength(cipher::InvalidLength))?,
        );
        let cipher = Aes256::new((&*seed_arr).into());
        let mut block1 = Zeroizing::new([0_u8; 16]);
        block1.copy_from_slice(&composite_key[..16]);
        let mut block2 = Zeroizing::new([0_u8; 16]);
        block2.copy_from_slice(&composite_key[16..]);
        let mut blocks = [GenericArray::from(*block1), GenericArray::from(*block2)];
        for _ in 0..self.rounds {
            cipher.encrypt_blocks(&mut blocks);
        }
        let [mut g1, mut g2] = blocks;
        block1.copy_from_slice(&g1);
        block2.copy_from_slice(&g2);
        g1.as_mut_slice().zeroize();
        g2.as_mut_slice().zeroize();

        Ok(super::calculate_sha256(&[&*block1, &*block2]))
    }
}

const _: () = {
    assert!(std::mem::size_of::<argon2::Block>() == 1024);
    assert!(std::mem::align_of::<argon2::Block>() <= 4096);
};

/// Backing storage for Argon2 working memory backed directly by anonymous OS pages on Unix/Windows
/// so large (e.g. 64 MiB) derivations are zeroized and returned to the OS immediately on drop,
/// avoiding deferred heap retention.
#[cfg(any(unix, windows))]
struct OsMappedBlocks {
    ptr: std::ptr::NonNull<argon2::Block>,
    len: usize,
    byte_len: usize,
}

#[cfg(any(unix, windows))]
impl OsMappedBlocks {
    fn new(block_count: usize) -> Result<Self, CryptographyError> {
        if block_count == 0 {
            return Ok(Self {
                ptr: std::ptr::NonNull::dangling(),
                len: 0,
                byte_len: 0,
            });
        }
        let byte_len = block_count
            .checked_mul(std::mem::size_of::<argon2::Block>())
            .ok_or(argon2::Error::MemoryTooMuch)?;

        #[cfg(unix)]
        let raw = {
            // SAFETY: Requesting anonymous private read/write pages with a non-zero checked length.
            let mapped = unsafe {
                libc::mmap(
                    std::ptr::null_mut(),
                    byte_len,
                    libc::PROT_READ | libc::PROT_WRITE,
                    libc::MAP_PRIVATE | libc::MAP_ANON,
                    -1,
                    0,
                )
            };
            if mapped == libc::MAP_FAILED || mapped.is_null() {
                return Err(CryptographyError::from(argon2::Error::MemoryTooMuch));
            }
            mapped
        };

        #[cfg(windows)]
        let raw = {
            use windows_sys::Win32::System::Memory::{
                VirtualAlloc, MEM_COMMIT, MEM_RESERVE, PAGE_READWRITE,
            };
            // SAFETY: Requesting committed anonymous private read/write pages with non-zero length.
            let mapped = unsafe {
                VirtualAlloc(
                    std::ptr::null(),
                    byte_len,
                    MEM_COMMIT | MEM_RESERVE,
                    PAGE_READWRITE,
                )
            };
            if mapped.is_null() {
                return Err(CryptographyError::from(argon2::Error::MemoryTooMuch));
            }
            mapped
        };

        if (raw as usize) % std::mem::align_of::<argon2::Block>() != 0 {
            #[cfg(unix)]
            // SAFETY: `raw` and `byte_len` came from a successful `mmap` call above.
            unsafe {
                let _ = libc::munmap(raw, byte_len);
            }
            #[cfg(windows)]
            // SAFETY: `raw` came from a successful `VirtualAlloc` call above.
            unsafe {
                let _ = windows_sys::Win32::System::Memory::VirtualFree(
                    raw,
                    0,
                    windows_sys::Win32::System::Memory::MEM_RELEASE,
                );
            }
            return Err(CryptographyError::from(argon2::Error::MemoryTooMuch));
        }

        let ptr = std::ptr::NonNull::new(raw.cast::<argon2::Block>())
            .ok_or(argon2::Error::MemoryTooMuch)?;
        Ok(Self {
            ptr,
            len: block_count,
            byte_len,
        })
    }
}

#[cfg(any(unix, windows))]
impl AsMut<[argon2::Block]> for OsMappedBlocks {
    fn as_mut(&mut self) -> &mut [argon2::Block] {
        if self.len == 0 {
            &mut []
        } else {
            // SAFETY: `self.ptr` points to `self.len` OS-zeroed, properly aligned, exclusively owned
            // `argon2::Block` elements valid for the lifetime of `self`.
            unsafe { std::slice::from_raw_parts_mut(self.ptr.as_ptr(), self.len) }
        }
    }
}

#[cfg(any(unix, windows))]
impl Drop for OsMappedBlocks {
    fn drop(&mut self) {
        if self.byte_len == 0 {
            return;
        }
        for block in self.as_mut().iter_mut() {
            block.zeroize();
        }
        let raw = self.ptr.as_ptr().cast();
        #[cfg(unix)]
        // SAFETY: `raw` and `self.byte_len` match the live `mmap` allocation owned by `self`.
        unsafe {
            let _ = libc::munmap(raw, self.byte_len);
        }
        #[cfg(windows)]
        // SAFETY: `raw` matches the live `VirtualAlloc` allocation owned by `self`.
        unsafe {
            let _ = windows_sys::Win32::System::Memory::VirtualFree(
                raw,
                0,
                windows_sys::Win32::System::Memory::MEM_RELEASE,
            );
        }
    }
}

#[cfg(not(any(unix, windows)))]
struct OsMappedBlocks(Vec<argon2::Block>);

#[cfg(not(any(unix, windows)))]
impl OsMappedBlocks {
    fn new(block_count: usize) -> Result<Self, CryptographyError> {
        Ok(Self(vec![argon2::Block::default(); block_count]))
    }
}

#[cfg(not(any(unix, windows)))]
impl AsMut<[argon2::Block]> for OsMappedBlocks {
    fn as_mut(&mut self) -> &mut [argon2::Block] {
        self.0.as_mut_slice()
    }
}

#[cfg(not(any(unix, windows)))]
impl Drop for OsMappedBlocks {
    fn drop(&mut self) {
        for block in self.0.iter_mut() {
            block.zeroize();
        }
    }
}

pub struct Argon2Kdf {
    pub memory: u64,
    pub salt: Vec<u8>,
    pub iterations: u64,
    pub parallelism: u32,
    pub version: argon2::Version,
    pub variant: argon2::Algorithm,
}

impl Kdf for Argon2Kdf {
    fn transform_key(
        &self,
        composite_key: &[u8; 32],
    ) -> Result<Zeroizing<[u8; 32]>, CryptographyError> {
        let mem_cost =
            u32::try_from(self.memory / 1024).map_err(|_| argon2::Error::MemoryTooMuch)?;
        let time_cost = u32::try_from(self.iterations).map_err(|_| argon2::Error::TimeTooSmall)?;
        let params = argon2::Params::new(mem_cost, time_cost, self.parallelism, Some(32))?;
        let mut blocks = OsMappedBlocks::new(params.block_count())?;
        let mut out = Zeroizing::new([0_u8; 32]);
        argon2::Argon2::new(self.variant, self.version, params).hash_password_into_with_memory(
            composite_key,
            &self.salt,
            &mut *out,
            &mut blocks,
        )?;
        drop(blocks);
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use argon2::{Algorithm, Argon2, Block, Params, Version};

    use super::{Argon2Kdf, Kdf, OsMappedBlocks};

    #[test]
    fn argon2_memory_is_interpreted_as_bytes() {
        let composite_key = [7_u8; 32];
        let salt = vec![9_u8; 32];
        let kdf = Argon2Kdf {
            memory: 64 * 1024,
            salt: salt.clone(),
            iterations: 1,
            parallelism: 1,
            version: Version::V0x13,
            variant: Algorithm::Argon2id,
        };

        let params = Params::new(64, 1, 1, Some(32)).expect("valid params");
        let mut ref_blocks = vec![Block::default(); params.block_count()];
        let mut expected = [0_u8; 32];
        Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
            .hash_password_into_with_memory(&composite_key, &salt, &mut expected, &mut ref_blocks)
            .expect("argon2 test vector should derive successfully");

        let actual: zeroize::Zeroizing<[u8; 32]> = kdf
            .transform_key(&composite_key)
            .expect("argon2 kdf should derive successfully");

        assert_eq!(actual.as_slice(), expected.as_slice());

        let invalid_salt_kdf = Argon2Kdf {
            memory: 64 * 1024,
            salt: Vec::new(),
            iterations: 1,
            parallelism: 1,
            version: Version::V0x13,
            variant: Algorithm::Argon2id,
        };
        assert!(invalid_salt_kdf.transform_key(&[7_u8; 32]).is_err());
    }

    #[test]
    fn argon2_multi_lane_variants_and_versions_match_reference() {
        let composite_key = [0x3c_u8; 32];
        let salt = vec![0xa5_u8; 32];
        let mut seen = Vec::new();
        for variant in [Algorithm::Argon2id, Algorithm::Argon2d] {
            for version in [Version::V0x13, Version::V0x10] {
                let kdf = Argon2Kdf {
                    memory: 64 * 1024,
                    salt: salt.clone(),
                    iterations: 2,
                    parallelism: 2,
                    version,
                    variant,
                };
                let params = Params::new(64, 2, 2, Some(32)).expect("valid params");
                let mut ref_blocks = vec![Block::default(); params.block_count()];
                let mut expected = [0_u8; 32];
                Argon2::new(variant, version, params)
                    .hash_password_into_with_memory(
                        &composite_key,
                        &salt,
                        &mut expected,
                        &mut ref_blocks,
                    )
                    .expect("reference derivation should succeed");
                let actual = kdf
                    .transform_key(&composite_key)
                    .expect("mapped derivation should succeed");
                assert_eq!(actual.as_slice(), expected.as_slice());
                assert!(!seen.contains(&*actual), "distinct variant/version outputs");
                seen.push(*actual);
            }
        }
    }

    #[test]
    fn os_mapped_blocks_handles_empty_and_aligned_allocations() {
        let mut empty = OsMappedBlocks::new(0).expect("empty mapping should succeed");
        assert!(empty.as_mut().is_empty());
        drop(empty);

        let mut mapped = OsMappedBlocks::new(64).expect("64-block mapping should succeed");
        let slice = mapped.as_mut();
        assert_eq!(slice.len(), 64);
        let addr = slice.as_ptr() as usize;
        assert_eq!(addr % std::mem::align_of::<Block>(), 0);
        for (idx, block) in slice.iter_mut().enumerate() {
            let words = block.as_mut();
            if let Some(first) = words.first_mut() {
                *first = idx as u64 + 1;
            }
        }
        drop(mapped);
    }

    #[test]
    fn aes_kdf_pipelined_blocks_match_single_block_rounds() {
        use aes::Aes256;
        use cipher::{BlockCipherEncrypt, KeyInit};
        use hybrid_array::Array as GenericArray;

        let seed = [0x42_u8; 32];
        let left = [0x17_u8; 16];
        let right = [0x29_u8; 16];
        let mut composite_key = [0_u8; 32];
        for (dst, &src) in composite_key.iter_mut().zip(left.iter().chain(right.iter())) {
            *dst = src;
        }
        let rounds = 17_u64;
        let actual = super::AesKdf {
            seed: seed.to_vec(),
            rounds,
        }
        .transform_key(&composite_key)
        .expect("aes kdf should derive successfully");

        let cipher = Aes256::new((&seed).into());
        let mut b1 = GenericArray::from(left);
        let mut b2 = GenericArray::from(right);
        for _ in 0..rounds {
            cipher.encrypt_block(&mut b1);
            cipher.encrypt_block(&mut b2);
        }
        let expected = super::super::calculate_sha256(&[b1.as_slice(), b2.as_slice()]);
        assert_eq!(actual.as_slice(), expected.as_slice());
    }
}
