//! Independent-client preservation probe. Never enabled in product builds.
use std::{
    fs::OpenOptions,
    io::{Read, Write},
    path::Path,
};

use keepass::{
    Database, DatabaseKey,
    config::{DatabaseConfig, KdfConfig, OuterCipherConfig},
    db::Kdbx4ReadLimits,
};

use crate::{MAX_DATABASE_BYTES, payload, preflight};

/// Only the explicitly marked synthetic workspace and fixed fixture credentials are accepted.
/// This deliberately exposes no arbitrary credential or overwrite interface.
pub fn roundtrip(
    workspace: &Path,
    profile: &str,
    mode: &str,
) -> Result<(), Box<dyn std::error::Error>> {
    if std::fs::read(workspace.join(".keeplune-interop-fixture"))? != b"synthetic-only-v1\n" {
        return Err("missing synthetic workspace marker".into());
    }
    let input = workspace.join("input.kdbx");
    if std::fs::symlink_metadata(&input)?.file_type().is_symlink()
        || std::fs::metadata(&input)?.len() > MAX_DATABASE_BYTES as u64
    {
        return Err("invalid synthetic input".into());
    }
    let mut encrypted = Vec::new();
    std::fs::File::open(input)?
        .take(MAX_DATABASE_BYTES as u64 + 1)
        .read_to_end(&mut encrypted)?;
    if encrypted.len() > MAX_DATABASE_BYTES {
        return Err("synthetic input exceeds budget".into());
    }
    preflight::check(&encrypted).map_err(|_| "synthetic header rejected")?;
    crate::write_safety::header(&encrypted).map_err(|_| "synthetic write policy rejected")?;
    let _permit = crate::DECODE_GATE.lock().map_err(|_| "codec unavailable")?;
    let fixture_key = || -> Result<DatabaseKey, Box<dyn std::error::Error>> {
        if !matches!(mode, "password" | "combo" | "keyfile" | "empty-combo") {
            return Err("invalid synthetic credential mode".into());
        }
        let mut key = DatabaseKey::new();
        if mode != "keyfile" {
            key = key.with_password(if mode == "empty-combo" {
                ""
            } else {
                "fixture-only"
            });
        }
        if mode != "password" {
            // This fixture intentionally accepts one known synthetic raw key only.
            let raw = std::fs::read(workspace.join("synthetic.keyx"))?;
            if raw != [7u8; 32] {
                return Err("unexpected synthetic keyfile".into());
            }
            key = key
                .with_keyfile(&mut raw.as_slice())
                .map_err(|_| "synthetic key rejected")?;
        }
        Ok(key)
    };
    let mut database = Database::parse_kdbx4_limited(
        &encrypted,
        fixture_key()?,
        &Kdbx4ReadLimits {
            payload_bytes: payload::MAX_PAYLOAD_BYTES,
            binary_bytes: payload::MAX_BINARY_BYTES,
            validate_payload: &|data| {
                crate::write_safety::payload(data)
                    .map_err(|_| keepass::db::DatabaseOpenError::UnsupportedVersion)
            },
        },
    )
    .map_err(|error| match error {
        keepass::db::DatabaseOpenError::UnsupportedVersion => "synthetic write policy rejected",
        _ => "synthetic decode failed",
    })?;
    if profile != "preserve" {
        let (kdf, cipher) = profile.split_once('-').ok_or("invalid fixture profile")?;
        database.config.outer_cipher_config = match cipher {
            "aes" => OuterCipherConfig::AES256,
            "chacha" => OuterCipherConfig::ChaCha20,
            _ => return Err("invalid fixture cipher".into()),
        };
        let KdfConfig::Argon2 { version, .. } = DatabaseConfig::default().kdf_config else {
            return Err("unexpected fixture default".into());
        };
        // Deliberately cheap KDFs ONLY for marked synthetic development fixtures.
        database.config.kdf_config = match kdf {
            "aes" => KdfConfig::Aes { rounds: 10 },
            "argon2d" => KdfConfig::Argon2 {
                memory: 65536,
                iterations: 1,
                parallelism: 1,
                version,
            },
            "argon2id" => KdfConfig::Argon2id {
                memory: 65536,
                iterations: 1,
                parallelism: 1,
                version,
            },
            _ => return Err("invalid fixture KDF".into()),
        };
    }
    let mut output = Vec::new();
    database
        .save(&mut output, fixture_key()?)
        .map_err(|_| "synthetic encode failed")?;
    if output.len() > MAX_DATABASE_BYTES {
        return Err("synthetic output exceeds budget".into());
    }
    // An experiment may reveal loss: never overwrite the independently produced input.
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(workspace.join("rust.kdbx"))?;
    file.write_all(&output)?;
    Ok(())
}
