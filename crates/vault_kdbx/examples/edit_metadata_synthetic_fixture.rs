//! Marker-restricted adapter interop candidate; no user overwrite or product entrypoint.
use std::{fs, io::Write, path::Path};
use vault_application::{UnlockCredentials, VaultCodec};
use vault_domain::{VaultMetadataEdit, VaultMutation};
use vault_kdbx::EditableKdbxCodec;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let directory = std::env::args_os()
        .nth(1)
        .ok_or("missing synthetic workspace")?;
    let mode = std::env::args().nth(2).ok_or("missing synthetic mode")?;
    let work = Path::new(&directory);
    if fs::read(work.join(".keeplune-interop-fixture"))? != b"synthetic-only-v1\n" {
        return Err("not a synthetic workspace".into());
    }
    let input = work.join("input.kdbx");
    let info = fs::symlink_metadata(&input)?;
    if !info.is_file()
        || info.file_type().is_symlink()
        || info.len() > vault_kdbx::MAX_DATABASE_BYTES as u64
    {
        return Err("invalid synthetic input".into());
    }
    let encrypted = fs::read(&input)?;
    let model = EditableKdbxCodec.unlock_with_credentials(
        &encrypted,
        UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        },
    )?;
    let edit = match mode.as_str() {
        "name" => VaultMetadataEdit {
            name: Some("Synthetic renamed 合成"),
            ..Default::default()
        },
        "count" => VaultMetadataEdit {
            history_max_items: Some(1),
            confirm_history_pruning: true,
            ..Default::default()
        },
        "size" => VaultMetadataEdit {
            history_max_size: Some(0),
            confirm_history_pruning: true,
            ..Default::default()
        },
        "unlimited" => VaultMetadataEdit {
            history_max_items: Some(-1),
            history_max_size: Some(-1),
            confirm_history_pruning: true,
            ..Default::default()
        },
        "recycle-enable" => VaultMetadataEdit {
            recycle_bin_enabled: Some(true),
            ..Default::default()
        },
        "recycle-disable" => VaultMetadataEdit {
            recycle_bin_enabled: Some(false),
            ..Default::default()
        },
        _ => return Err("invalid synthetic mode".into()),
    };
    let candidate = model.stage_mutation(VaultMutation::EditMetadata { edit, revision: 0 })?;
    let mut output = fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(work.join("rust.kdbx"))?;
    output.write_all(&candidate.encrypted)?;
    output.sync_all()?;
    if fs::read(&input)? != encrypted {
        return Err("synthetic source changed".into());
    }
    println!("PASS: synthetic metadata candidate; original unchanged");
    Ok(())
}
