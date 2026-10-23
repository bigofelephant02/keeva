//! Explicit development tool for an authorized synthetic fixture. Never writes the file.
use std::{
    fs::File,
    io::{self, BufRead, Read},
};
use vault_application::{CoreHost, UnlockCredentials};
use vault_domain::CoreError;
use vault_kdbx::{KdbxCodec, MAX_DATABASE_BYTES, MAX_KEYFILE_BYTES};
use zeroize::Zeroizing;

fn run() -> Result<(), CoreError> {
    let path = std::env::args_os()
        .nth(1)
        .ok_or(CoreError::InvalidArgument)?;
    let expected_total = std::env::args()
        .nth(2)
        .map(|value| value.parse::<u64>().map_err(|_| CoreError::InvalidArgument))
        .transpose()?;
    let mut encrypted = vec![];
    File::open(path)
        .map_err(|_| CoreError::NotFound)?
        .take(MAX_DATABASE_BYTES as u64 + 1)
        .read_to_end(&mut encrypted)
        .map_err(|_| CoreError::InvalidDatabase)?;
    let mut password = Zeroizing::new(String::new());
    io::stdin()
        .lock()
        .take(4098)
        .read_line(&mut password)
        .map_err(|_| CoreError::InvalidArgument)?;
    let keyfile = std::env::args_os()
        .nth(3)
        .map(|path| {
            let mut bytes = Zeroizing::new(Vec::new());
            File::open(path)
                .map_err(|_| CoreError::NotFound)?
                .take(MAX_KEYFILE_BYTES as u64 + 1)
                .read_to_end(&mut bytes)
                .map_err(|_| CoreError::InvalidKeyFile)?;
            Ok::<_, CoreError>(bytes)
        })
        .transpose()?;
    let keyfile_only = std::env::args().nth(4).as_deref() == Some("keyfile-only");
    let host = CoreHost::default();
    let token = host.unlock_with_credentials(
        &KdbxCodec,
        &encrypted,
        UnlockCredentials {
            password: if keyfile_only {
                None
            } else {
                Some(password.trim_end_matches(['\r', '\n']))
            },
            keyfile: keyfile.as_deref().map(Vec::as_slice),
        },
    )?;
    let page = host.page(token, 0, 1)?;
    if expected_total.is_some_and(|expected| page.total != expected) {
        return Err(CoreError::InvalidDatabase);
    }
    drop(page); // No decrypted fields or full projection in output.
    host.lock(token.handle)?;
    if host.page(token, 0, 1).err() != Some(CoreError::StaleEpoch) {
        return Err(CoreError::Internal);
    }
    host.close(token.handle)?;
    host.shutdown();
    println!("PASS: bounded synthetic KDBX unlock, page, lock and close (read-only)");
    Ok(())
}

fn main() {
    if let Err(error) = run() {
        eprintln!("Synthetic fixture check failed: {error}");
        std::process::exit(1);
    }
}
