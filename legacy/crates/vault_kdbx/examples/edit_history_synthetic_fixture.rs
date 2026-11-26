//! Marker-restricted, fixed-credential interop edit. Never a product entrypoint.
use std::{fs, io::Write, path::Path};
use vault_application::{
    CoreHost, UnlockCredentials,
    storage::{MemoryStorage, StorageProvider},
};
use vault_domain::FieldEdit;
use vault_kdbx::EditableKdbxCodec;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let directory = std::env::args_os()
        .nth(1)
        .ok_or("missing synthetic workspace")?;
    let work = Path::new(&directory);
    if fs::read(work.join(".keeplune-interop-fixture"))? != b"synthetic-only-v1\n" {
        return Err("not a synthetic workspace".into());
    }
    let input = work.join("input.kdbx");
    if fs::symlink_metadata(&input)?.file_type().is_symlink() {
        return Err("symlink source refused".into());
    }
    let encrypted = fs::read(&input)?;
    let host = CoreHost::default();
    let source = host.source_create()?;
    host.source_read_publish(host.source_read_begin(source)?, &encrypted)?;
    let token = host.unlock_source(
        &EditableKdbxCodec,
        source,
        UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        },
    )?;
    let storage = MemoryStorage::default();
    storage.commit("synthetic", &encrypted, None)?;
    let binding = host.save_attach(token, &storage.read_snapshot("synthetic")?)?;
    let entry = host
        .page(token, 0, 100)?
        .entries
        .into_iter()
        .find(|entry| {
            host.history_page(token, &entry.id, 0, 1)
                .is_ok_and(|page| page.total >= 2)
        })
        .ok_or("missing synthetic history")?;
    let changes = [FieldEdit {
        name: "Title".into(),
        value: "Synthetic edited history".into(),
        protected: None,
        remove: false,
    }];
    let plan = host.edit_prepare(token, binding, &entry.id, &changes)?;
    let output = plan.encrypted();
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(work.join("rust.kdbx"))?;
    file.write_all(output)?;
    file.sync_all()?;
    if fs::read(input)? != encrypted {
        return Err("source changed".into());
    }
    println!("PASS: synthetic staged history edit and encrypted candidate");
    Ok(())
}
