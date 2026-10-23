//! Fixed-credential, marked synthetic workspace only. Prints coarse status, never fields.
use std::{io::Read, path::PathBuf};
use vault_application::{CoreHost, UnlockCredentials};
use vault_domain::CoreError;
use vault_kdbx::{KdbxCodec, MAX_DATABASE_BYTES};

fn run() -> Result<(), CoreError> {
    let work = PathBuf::from(
        std::env::args_os()
            .nth(1)
            .ok_or(CoreError::InvalidArgument)?,
    );
    if std::fs::read(work.join(".keeplune-interop-fixture"))
        .map_err(|_| CoreError::InvalidArgument)?
        != b"synthetic-only-v1\n"
    {
        return Err(CoreError::InvalidArgument);
    }
    let mode = std::env::args().nth(2).unwrap_or_else(|| "password".into());
    if !matches!(
        mode.as_str(),
        "password" | "combo" | "keyfile" | "empty-combo"
    ) {
        return Err(CoreError::InvalidArgument);
    }
    let mut encrypted = vec![];
    std::fs::File::open(work.join("input.kdbx"))
        .map_err(|_| CoreError::NotFound)?
        .take(MAX_DATABASE_BYTES as u64 + 1)
        .read_to_end(&mut encrypted)
        .map_err(|_| CoreError::InvalidDatabase)?;
    let key = [7u8; 32];
    let host = CoreHost::default();
    let token = host.unlock_with_credentials(
        &KdbxCodec,
        &encrypted,
        UnlockCredentials {
            password: if mode == "keyfile" {
                None
            } else {
                Some(if mode == "empty-combo" {
                    ""
                } else {
                    "fixture-only"
                })
            },
            keyfile: if mode == "password" { None } else { Some(&key) },
        },
    )?;
    let status = host.write_status(token)?;
    println!(
        "{}",
        serde_json::to_string(&status).map_err(|_| CoreError::Internal)?
    );
    host.shutdown();
    Ok(())
}
fn main() {
    if let Err(error) = run() {
        eprintln!("Synthetic write status failed: {error}");
        std::process::exit(1);
    }
}
