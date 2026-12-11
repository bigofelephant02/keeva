use std::convert::TryInto;

use aes::Aes256;
#[cfg(feature = "save_kdbx4")]
use cipher::BlockModeEncrypt;
use cipher::{block_padding::Pkcs7, BlockModeDecrypt};
use hybrid_array::Array as GenericArray;
use salsa20::{
    cipher::{KeyIvInit, StreamCipher},
    Salsa20,
};
use zeroize::{Zeroize, ZeroizeOnDrop, Zeroizing};

use crate::crypt::{calculate_sha256, CryptographyError};

pub(crate) trait Cipher {
    #[cfg(feature = "save_kdbx4")]
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError>;
    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError>;

    #[cfg(feature = "save_kdbx4")]
    /// The number of bytes expected by the cipher as an initialization vector.
    fn iv_size() -> usize
    where
        Self: Sized;

    #[cfg(feature = "save_kdbx4")]
    /// The number of bytes expected by the cipher as a key.
    fn key_size() -> usize
    where
        Self: Sized;
}

#[cfg(feature = "save_kdbx4")]
type Aes256CbcEncryptor = cbc::Encryptor<Aes256>;
type Aes256CbcDecryptor = cbc::Decryptor<Aes256>;
#[derive(Zeroize, ZeroizeOnDrop)]
pub(crate) struct AES256Cipher {
    key: Zeroizing<Vec<u8>>,
    iv: Zeroizing<Vec<u8>>,
}

impl AES256Cipher {
    pub(crate) fn new(key: &[u8], iv: &[u8]) -> Result<Self, CryptographyError> {
        Ok(AES256Cipher {
            key: Zeroizing::new(Vec::from(key)),
            iv: Zeroizing::new(Vec::from(iv)),
        })
    }
}

impl Cipher for AES256Cipher {
    #[cfg(feature = "save_kdbx4")]
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let cipher = Aes256CbcEncryptor::new_from_slices(&self.key, &self.iv)?;

        let ciphertext = cipher.encrypt_padded_vec::<Pkcs7>(plaintext);

        Ok(Zeroizing::new(ciphertext))
    }
    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let mut out = Zeroizing::new(vec![0; ciphertext.len()]);

        let cipher = Aes256CbcDecryptor::new_from_slices(&self.key[..], &self.iv[..])?;

        let len = cipher.decrypt_padded_b2b::<Pkcs7>(ciphertext, &mut out)?.len();
        if let Some(tail) = out.get_mut(len..) {
            tail.zeroize();
        }
        out.truncate(len);

        Ok(out)
    }

    #[cfg(feature = "save_kdbx4")]
    fn iv_size() -> usize {
        16
    }

    #[cfg(feature = "save_kdbx4")]
    fn key_size() -> usize {
        32
    }
}

#[cfg(feature = "save_kdbx4")]
type TwofishCbcEncryptor = cbc::Encryptor<twofish::Twofish>;
type TwofishCbcDecryptor = cbc::Decryptor<twofish::Twofish>;
#[derive(Zeroize, ZeroizeOnDrop)]
pub(crate) struct TwofishCipher {
    key: Zeroizing<Vec<u8>>,
    iv: Zeroizing<Vec<u8>>,
}

impl TwofishCipher {
    pub(crate) fn new(key: &[u8], iv: &[u8]) -> Result<Self, CryptographyError> {
        Ok(TwofishCipher {
            key: Zeroizing::new(Vec::from(key)),
            iv: Zeroizing::new(Vec::from(iv)),
        })
    }
}

impl Cipher for TwofishCipher {
    #[cfg(feature = "save_kdbx4")]
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let cipher = TwofishCbcEncryptor::new_from_slices(&self.key, &self.iv)?;

        let ciphertext = cipher.encrypt_padded_vec::<twofish::cipher::block_padding::Pkcs7>(plaintext);

        Ok(Zeroizing::new(ciphertext))
    }

    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let mut out = Zeroizing::new(vec![0; ciphertext.len()]);
        let cipher = TwofishCbcDecryptor::new_from_slices(&self.key, &self.iv)?;

        let len = cipher
            .decrypt_padded_b2b::<twofish::cipher::block_padding::Pkcs7>(ciphertext, &mut out)?
            .len();
        if let Some(tail) = out.get_mut(len..) {
            tail.zeroize();
        }
        out.truncate(len);

        Ok(out)
    }

    #[cfg(feature = "save_kdbx4")]
    fn iv_size() -> usize {
        16
    }

    #[cfg(feature = "save_kdbx4")]
    fn key_size() -> usize {
        32
    }
}

pub(crate) struct Salsa20Cipher {
    cipher: salsa20::Salsa20,
}

impl Salsa20Cipher {
    pub(crate) fn new(key: &[u8]) -> Result<Self, CryptographyError> {
        let key = calculate_sha256(&[key]);
        let iv = GenericArray::from([0xE8, 0x30, 0x09, 0x4B, 0x97, 0x20, 0x5D, 0x2A]);

        Ok(Salsa20Cipher {
            cipher: Salsa20::new((&*key).into(), &iv),
        })
    }
}

impl Cipher for Salsa20Cipher {
    #[cfg(feature = "save_kdbx4")]
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let mut buffer = Zeroizing::new(Vec::from(plaintext));
        self.cipher.apply_keystream(&mut buffer);
        Ok(buffer)
    }
    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let mut buffer = Zeroizing::new(Vec::from(ciphertext));
        self.cipher.apply_keystream(&mut buffer);
        Ok(buffer)
    }

    #[cfg(feature = "save_kdbx4")]
    fn iv_size() -> usize {
        // or 16
        32
    }

    #[cfg(feature = "save_kdbx4")]
    fn key_size() -> usize {
        32
    }
}

pub(crate) struct ChaCha20Cipher {
    cipher: chacha20::ChaCha20,
}

impl ChaCha20Cipher {
    /// Create as an inner cipher by splitting up a SHA512 hash
    #[allow(clippy::indexing_slicing)] // Slicing is safe because SHA512 output is always 64 bytes
    pub(crate) fn new(key: &[u8]) -> Result<Self, CryptographyError> {
        let iv = crate::crypt::calculate_sha512(&[key]);

        let key: Zeroizing<[u8; 32]> = Zeroizing::new(
            iv[0..32]
                .try_into()
                .map_err(|_| CryptographyError::InvalidLength(cipher::InvalidLength))?,
        );
        let nonce: Zeroizing<[u8; 12]> = Zeroizing::new(
            iv[32..44]
                .try_into()
                .map_err(|_| CryptographyError::InvalidLength(cipher::InvalidLength))?,
        );

        Ok(ChaCha20Cipher {
            cipher: chacha20::ChaCha20::new((&*key).into(), (&*nonce).into()),
        })
    }

    /// Create as an outer cipher by separately-specified key and iv
    pub(crate) fn new_key_iv(key: &[u8], iv: &[u8]) -> Result<Self, CryptographyError> {
        Ok(ChaCha20Cipher {
            cipher: chacha20::ChaCha20::new_from_slices(key, iv)?,
        })
    }
}

impl Cipher for ChaCha20Cipher {
    #[cfg(feature = "save_kdbx4")]
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let mut buffer = Zeroizing::new(Vec::from(plaintext));
        self.cipher.apply_keystream(&mut buffer);
        Ok(buffer)
    }
    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        let mut buffer = Zeroizing::new(Vec::from(ciphertext));
        self.cipher.apply_keystream(&mut buffer);
        Ok(buffer)
    }

    #[cfg(feature = "save_kdbx4")]
    fn iv_size() -> usize {
        12
    }

    #[cfg(feature = "save_kdbx4")]
    fn key_size() -> usize {
        32
    }
}

pub(crate) struct PlainCipher;
impl PlainCipher {
    pub(crate) fn new(_: &[u8]) -> Result<Self, CryptographyError> {
        Ok(PlainCipher)
    }
}
impl Cipher for PlainCipher {
    #[cfg(feature = "save_kdbx4")]
    fn encrypt(&mut self, plaintext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        Ok(Zeroizing::new(Vec::from(plaintext)))
    }
    fn decrypt(&mut self, ciphertext: &[u8]) -> Result<Zeroizing<Vec<u8>>, CryptographyError> {
        Ok(Zeroizing::new(Vec::from(ciphertext)))
    }

    #[cfg(feature = "save_kdbx4")]
    fn iv_size() -> usize {
        1
    }

    #[cfg(feature = "save_kdbx4")]
    fn key_size() -> usize {
        1
    }
}

#[cfg(all(test, feature = "save_kdbx4"))]
mod zeroize_tests {
    use super::*;
    use zeroize::{ZeroizeOnDrop, Zeroizing};

    fn assert_zeroize_on_drop<T: ZeroizeOnDrop>(_value: &T) {}

    #[test]
    fn aes_and_twofish_hold_zeroized_keys_and_return_zeroizing_plaintext() {
        let key = [0x11_u8; 32];
        let iv = [0x22_u8; 16];

        let mut aes = AES256Cipher::new(&key, &iv).unwrap_or_else(|_| unreachable!());
        assert_zeroize_on_drop(&aes);
        let mut twofish = TwofishCipher::new(&key, &iv).unwrap_or_else(|_| unreachable!());
        assert_zeroize_on_drop(&twofish);

        for len in [0_usize, 1, 15, 16, 17, 31, 32, 33] {
            let input: Vec<u8> = (0..len).map(|i| (i as u8).wrapping_mul(7)).collect();
            let ct_aes: Zeroizing<Vec<u8>> = aes.encrypt(&input).unwrap_or_else(|_| unreachable!());
            let pt_aes: Zeroizing<Vec<u8>> = aes.decrypt(&ct_aes).unwrap_or_else(|_| unreachable!());
            assert_eq!(&*pt_aes, &input);

            let ct_tf: Zeroizing<Vec<u8>> = twofish.encrypt(&input).unwrap_or_else(|_| unreachable!());
            let pt_tf: Zeroizing<Vec<u8>> = twofish.decrypt(&ct_tf).unwrap_or_else(|_| unreachable!());
            assert_eq!(&*pt_tf, &input);
        }

        // Corrupted padding must return Err without panicking.
        let mut bad_aes = aes.encrypt(b"synthetic-secret-pad").unwrap_or_else(|_| unreachable!());
        if let Some(last) = bad_aes.last_mut() {
            *last ^= 0xff;
        }
        assert!(matches!(aes.decrypt(&bad_aes), Err(CryptographyError::InvalidPadding(_))));

        let mut bad_tf = twofish.encrypt(b"synthetic-secret-pad").unwrap_or_else(|_| unreachable!());
        if let Some(last) = bad_tf.last_mut() {
            *last ^= 0xff;
        }
        assert!(matches!(twofish.decrypt(&bad_tf), Err(CryptographyError::InvalidPadding(_))));
    }
}
