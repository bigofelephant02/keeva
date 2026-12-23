use cipher::{InvalidLength, KeyInit};
use hmac::{Hmac, Mac};
#[cfg(feature = "challenge_response")]
use sha1::Sha1;
use sha2::{Digest, Sha256, Sha512};
use thiserror::Error;
use zeroize::{Zeroize, Zeroizing};

pub(crate) mod ciphers;
pub(crate) mod kdf;

pub(crate) fn calculate_hmac(elements: &[&[u8]], key: &[u8]) -> Result<Zeroizing<[u8; 32]>, InvalidLength> {
    type HmacSha256 = Hmac<Sha256>;
    let mut mac = HmacSha256::new_from_slice(key)?;

    for element in elements {
        mac.update(element);
    }

    let mut result = mac.finalize().into_bytes();
    let out = Zeroizing::new(result.into());
    result.as_mut_slice().zeroize();
    Ok(out)
}

#[cfg(feature = "challenge_response")]
pub(crate) fn calculate_hmac_sha1(
    elements: &[&[u8]],
    key: &[u8],
) -> Result<Zeroizing<[u8; 20]>, InvalidLength> {
    type HmacSha1 = Hmac<Sha1>;
    let mut mac = HmacSha1::new_from_slice(key)?;

    for element in elements {
        mac.update(element);
    }

    let mut result = mac.finalize().into_bytes();
    let out = Zeroizing::new(result.into());
    result.as_mut_slice().zeroize();
    Ok(out)
}

pub(crate) fn calculate_sha256(elements: &[&[u8]]) -> Zeroizing<[u8; 32]> {
    let mut digest = Sha256::new();

    for element in elements {
        digest.update(element);
    }

    let mut result = digest.finalize();
    let out = Zeroizing::new(result.into());
    result.as_mut_slice().zeroize();
    out
}

pub(crate) fn calculate_sha512(elements: &[&[u8]]) -> Zeroizing<[u8; 64]> {
    let mut digest = Sha512::new();

    for element in elements {
        digest.update(element);
    }

    let mut result = digest.finalize();
    let out = Zeroizing::new(result.into());
    result.as_mut_slice().zeroize();
    out
}

/// Errors that can occur during cryptographic operations
#[derive(Error, Debug)]
#[non_exhaustive]
pub enum CryptographyError {
    /// An invalid key length was provided
    #[error(transparent)]
    InvalidLength(#[from] InvalidLength),

    /// Data has invalid padding
    #[error(transparent)]
    InvalidPadding(#[from] cipher::block_padding::Error),

    /// Errors related to the Argon2 key derivation function
    #[error("Argon2 error: {0}")]
    Argon2(argon2::Error),
}

impl From<argon2::Error> for CryptographyError {
    fn from(err: argon2::Error) -> Self {
        Self::Argon2(err)
    }
}
