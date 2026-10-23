//! Internal marker-restricted qualification only. No user credentials or vaults.
use std::{fs, io::Write, path::Path};
use vault_application::{CoreHost, UnlockCredentials};
use vault_kdbx::{EditableKdbxCodec, UpgradeCopyCodec};
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let directory = std::env::args_os()
        .nth(1)
        .ok_or("missing synthetic directory")?;
    let work = Path::new(&directory);
    if fs::read(work.join(".keeplune-interop-fixture"))? != b"synthetic-only-v1\n" {
        return Err("not synthetic workspace".into());
    }
    let mode = std::env::args().nth(2).ok_or("missing synthetic mode")?;
    if !matches!(
        mode.as_str(),
        "password" | "combo" | "keyfile" | "empty-combo"
    ) {
        return Err("invalid synthetic mode".into());
    }
    let keyfile = if mode == "password" {
        None
    } else {
        Some(fs::read(work.join("synthetic.keyx"))?)
    };
    let credentials = || UnlockCredentials {
        password: match mode.as_str() {
            "keyfile" => None,
            "empty-combo" => Some(""),
            _ => Some("fixture-only"),
        },
        keyfile: keyfile.as_deref(),
    };
    let original = fs::read(work.join("input.kdbx"))?;
    assert_eq!(&original[8..12], &[0, 0, 4, 0]);
    let host = CoreHost::default();
    let source = host.source_create()?;
    host.source_read_publish(host.source_read_begin(source)?, &original)?;
    assert!(
        host.unlock_source(&EditableKdbxCodec, source, credentials())
            .is_err()
    );
    // The dedicated copy authenticator must reject wrong credentials too.
    let wrong_key = [8u8; 32];
    let wrong = UnlockCredentials {
        password: if mode == "keyfile" {
            None
        } else {
            Some("synthetic-wrong")
        },
        keyfile: if mode == "keyfile" {
            Some(&wrong_key)
        } else {
            keyfile.as_deref()
        },
    };
    assert!(matches!(
        host.unlock_source(&UpgradeCopyCodec, source, wrong),
        Err(vault_domain::CoreError::AuthenticationFailed)
    ));
    let token = host.unlock_source(&UpgradeCopyCodec, source, credentials())?;
    assert!(!host.write_status(token)?.can_save);
    let first = host.page(token, 0, 1)?.entries[0].id.clone();
    let title = host.field_value(token, &first, "Title")?;
    // A copy-only model cannot be used as an in-place session writer.
    use vault_application::storage::{MemoryStorage, StorageProvider};
    let storage = MemoryStorage::default();
    storage.commit("source", &original, None)?;
    if let Ok(binding) = host.save_attach(token, &storage.read_snapshot("source")?) {
        assert!(host.save_prepare_session(token, binding).is_err());
        assert!(
            host.edit_title(token, binding, &first, "synthetic forbidden edit")
                .is_err()
        );
    }
    let plan = host.prepare_upgrade_copy(token)?;
    let bytes = host.upgrade_copy_candidate(&plan)?;
    assert_eq!(&bytes[8..12], &[1, 0, 4, 0]);
    // Only this internal tool owns an explicit create-only synthetic output.
    let mut output = fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(work.join("rust.kdbx"))?;
    output.write_all(bytes)?;
    output.sync_all()?;
    let fresh = CoreHost::default();
    let reopened = fresh.unlock_with_credentials(&EditableKdbxCodec, bytes, credentials())?;
    assert!(fresh.field_value(reopened, &first, "Title")?.value == title.value);
    assert!(fs::read(work.join("input.kdbx"))? == original);
    host.lock_all()?;
    assert!(host.upgrade_copy_candidate(&plan).is_err());
    assert!(host.prepare_upgrade_copy(token).is_err());
    println!(
        "PASS: synthetic 4.0 copy upgrade, source unchanged, qualified 4.1 reopen and lock revocation"
    );
    Ok(())
}
