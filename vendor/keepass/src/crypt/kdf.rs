use std::convert::TryInto;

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

pub struct Argon2Kdf {
    pub memory: u64,
    pub salt: Vec<u8>,
    pub iterations: u64,
    pub parallelism: u32,
    pub version: argon2::Version,
    pub variant: argon2::Variant,
}

impl Kdf for Argon2Kdf {
    fn transform_key(
        &self,
        composite_key: &[u8; 32],
    ) -> Result<Zeroizing<[u8; 32]>, CryptographyError> {
        // Disable Argon2 multithreading on wasm32 targets to avoid panics on platforms without thread support.
        let thread_mode = if cfg!(target_arch = "wasm32") {
            argon2::ThreadMode::Sequential
        } else {
            argon2::ThreadMode::Parallel
        };

        let config = argon2::Config {
            thread_mode,
            ad: &[],
            hash_length: 32,
            lanes: self.parallelism,
            mem_cost: (self.memory / 1024) as u32,
            secret: &[],
            time_cost: self.iterations as u32,
            variant: self.variant,
            version: self.version,
        };

        let key = Zeroizing::new(argon2::hash_raw(composite_key, &self.salt, &config)?);
        let bytes: &[u8; 32] = key
            .as_slice()
            .try_into()
            .map_err(|_| CryptographyError::InvalidLength(cipher::InvalidLength))?;
        Ok(Zeroizing::new(*bytes))
    }
}

#[cfg(test)]
mod tests {
    use argon2::{hash_raw, Config, ThreadMode, Variant, Version};

    use super::{Argon2Kdf, Kdf};

    #[test]
    fn argon2_memory_is_interpreted_as_bytes() {
        let composite_key = [7_u8; 32];
        let salt = vec![9_u8; 32];
        let kdf = Argon2Kdf {
            memory: 64 * 1024,
            salt: salt.clone(),
            iterations: 1,
            parallelism: 1,
            version: Version::Version13,
            variant: Variant::Argon2id,
        };

        let expected = hash_raw(
            &composite_key,
            &salt,
            &Config {
                thread_mode: ThreadMode::Parallel,
                ad: &[],
                hash_length: 32,
                lanes: 1,
                mem_cost: 64,
                secret: &[],
                time_cost: 1,
                variant: Variant::Argon2id,
                version: Version::Version13,
            },
        )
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
            version: Version::Version13,
            variant: Variant::Argon2id,
        };
        assert!(invalid_salt_kdf.transform_key(&[7_u8; 32]).is_err());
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
