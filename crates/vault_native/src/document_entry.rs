//! Document-provider entry adapter. Only encrypted staging files cross platforms.
use crate::api::BridgeReadError as Error;
#[cfg(all(test, windows))]
mod windows_mutation_tests;
#[cfg(any(unix, windows))]
use std::io::Read;

#[cfg(all(windows, any(test, feature = "windows-local-write")))]
pub(super) mod windows_publication;
#[cfg(all(windows, any(test, feature = "windows-local-write")))]
pub(super) mod windows_save_scope;
#[cfg(all(test, windows))]
use windows_publication::{NamespaceAction, publish};
#[cfg(all(test, windows))]
use windows_save_scope::{observe_selected_transaction, open_transaction};

#[cfg(windows)]
pub(crate) fn same_recent_file_reference(left: &str, right: &str) -> bool {
    use std::path::Path;
    // Limit filesystem queries to alternate spellings of the same selection.
    let spelling = |reference: &str| {
        reference
            .strip_prefix(r"\\?\")
            .unwrap_or(reference)
            .replace('/', "\\")
    };
    if !spelling(left).eq_ignore_ascii_case(&spelling(right)) {
        return false;
    }
    let (left, right) = (Path::new(left), Path::new(right));
    left.is_absolute()
        && right.is_absolute()
        && matches!((left.canonicalize(), right.canonicalize()), (Ok(left), Ok(right)) if left == right)
}

#[cfg(windows)]
static SELECTED_PATHS: std::sync::Mutex<std::collections::BTreeMap<(u64, u64), SelectedDocument>> =
    std::sync::Mutex::new(std::collections::BTreeMap::new());

#[cfg(windows)]
struct SelectedDocument {
    path: std::path::PathBuf,
    stamp: Option<DocumentStamp>,
}

#[cfg(windows)]
#[derive(Clone, Copy, PartialEq, Eq)]
struct DocumentStamp {
    identity: FileIdentity,
    last_write: i64,
    change_time: i64,
}

#[cfg(windows)]
fn document_stamp(file: &std::fs::File) -> Option<DocumentStamp> {
    let identity = file_identity(file)?;
    let (last_write, change_time) = file_write_times(file)?;
    Some(DocumentStamp {
        identity,
        last_write,
        change_time,
    })
}

#[cfg(windows)]
#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(C)]
struct FileIdentity {
    volume: u64,
    identifier: [u8; 16],
}

#[cfg(windows)]
#[link(name = "kernel32")]
unsafe extern "system" {
    fn GetFileInformationByHandleEx(
        file: std::os::windows::io::RawHandle,
        class: i32,
        output: *mut std::ffi::c_void,
        size: u32,
    ) -> i32;
}

#[cfg(windows)]
fn file_identity(file: &std::fs::File) -> Option<FileIdentity> {
    use std::os::windows::io::AsRawHandle;
    const FILE_ID_INFO: i32 = 18;
    let mut identity = FileIdentity {
        volume: 0,
        identifier: [0; 16],
    };
    let success = unsafe {
        GetFileInformationByHandleEx(
            file.as_raw_handle(),
            FILE_ID_INFO,
            std::ptr::from_mut(&mut identity).cast(),
            std::mem::size_of::<FileIdentity>() as u32,
        )
    };
    (success != 0).then_some(identity)
}

#[cfg(windows)]
fn file_write_times(file: &std::fs::File) -> Option<(i64, i64)> {
    use std::os::windows::io::AsRawHandle;
    #[repr(C)]
    #[derive(Default)]
    struct FileBasicInfo {
        creation: i64,
        last_access: i64,
        last_write: i64,
        change_time: i64,
        attributes: u32,
    }
    const FILE_BASIC_INFO: i32 = 0;
    let mut info = FileBasicInfo::default();
    let success = unsafe {
        GetFileInformationByHandleEx(
            file.as_raw_handle(),
            FILE_BASIC_INFO,
            std::ptr::from_mut(&mut info).cast(),
            std::mem::size_of::<FileBasicInfo>() as u32,
        )
    };
    (success != 0).then_some((info.last_write, info.change_time))
}

#[cfg(all(test, windows))]
#[test]
#[ignore = "launched by the Windows transaction test"]
fn windows_shared_transaction_child() {
    let directory =
        std::path::PathBuf::from(std::env::var_os("KEELUNE_TRANSACTION_TEST_DIR").unwrap());
    let point = std::env::var("KEELUNE_TRANSACTION_TEST_POINT").unwrap();
    let name = "synthetic.kdbx";
    let destination = directory.join(name);
    let transaction = open_transaction(&destination, publish_transaction_probe).unwrap();
    let base = transaction.read_snapshot(name).unwrap();
    let candidate = std::fs::read(directory.join("candidate.kdbx")).unwrap();
    let result = transaction.commit_with_hook(name, &candidate, Some(base.version), &mut |stage| {
        park_transaction_probe_at(&format!("{stage:?}"))
    });
    panic!("transaction did not reach {point}: {result:?}");
}

#[cfg(all(test, windows))]
fn park_transaction_probe_at(stage: &str) -> std::io::Result<()> {
    if std::env::var("KEELUNE_TRANSACTION_TEST_POINT").as_deref() != Ok(stage) {
        return Ok(());
    }
    use std::io::Write;
    let mut stdout = std::io::stdout().lock();
    writeln!(stdout, "\nkeelune-checkpoint:{stage}")?;
    stdout.flush()?;
    drop(stdout);
    loop {
        std::thread::park();
    }
}

#[cfg(all(test, windows))]
fn transactional_replace_probe(
    replacement: vault_storage::windows_transaction::WindowsReplacement<'_>,
    fence: impl FnOnce(NamespaceAction<'_>) -> std::io::Result<()>,
) -> std::io::Result<()> {
    let prepared = windows_publication::prepare_replacement(replacement, || {
        park_transaction_probe_at("NativeFilesVerified")
    })?;
    park_transaction_probe_at("BeforeNativeCommit")?;
    fence(Box::new(|| {
        prepared.commit(|| park_transaction_probe_at("OriginalDisplaced"))
    }))?;
    park_transaction_probe_at("AfterNativeCommit")
}

#[cfg(all(test, windows))]
fn publish_transaction_probe(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
) -> std::io::Result<()> {
    publish_transaction_probe_with_fence(mutation, |action| action())
}

#[cfg(all(test, windows))]
fn publish_transaction_probe_with_fence(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
    fence: impl FnOnce(NamespaceAction<'_>) -> std::io::Result<()>,
) -> std::io::Result<()> {
    publish(mutation, fence, park_transaction_probe_at)
}

#[cfg(all(test, windows))]
fn run_windows_keepassxc(
    client: &std::ffi::OsStr,
    command: &str,
    target: &std::path::Path,
    tail: &[&str],
) {
    use std::{
        io::Write,
        os::windows::process::CommandExt,
        process::{Command, Stdio},
    };
    let mut process = Command::new(client)
        .args([command, "--quiet"])
        .arg(target)
        .args(tail)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags(0x08000000)
        .spawn()
        .unwrap();
    process
        .stdin
        .take()
        .unwrap()
        .write_all(b"fixture-only\n")
        .unwrap();
    let status = process.wait().unwrap();
    assert!(status.success(), "KeePassXC {command} failed: {status}");
}

#[cfg(all(test, windows))]
#[test]
#[ignore = "requires a dedicated Windows test volume with 1–12 MiB free"]
fn windows_transaction_preserves_original_on_real_disk_full() {
    use std::os::windows::ffi::OsStrExt;
    use vault_application::storage::StorageError;
    use vault_storage::windows_transaction::Recovery;
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetDiskFreeSpaceExW(
            path: *const u16,
            available: *mut u64,
            total: *mut u64,
            free: *mut u64,
        ) -> i32;
    }
    let parent = std::path::PathBuf::from(
        std::env::var_os("KEELUNE_DISK_FULL_TEST_VOLUME")
            .expect("set KEELUNE_DISK_FULL_TEST_VOLUME to a dedicated small volume"),
    );
    assert!(parent.is_absolute() && parent.is_dir());
    let encoded: Vec<_> = parent.as_os_str().encode_wide().chain([0]).collect();
    let mut available = 0;
    let mut total = 0;
    assert_ne!(
        unsafe {
            GetDiskFreeSpaceExW(
                encoded.as_ptr(),
                &mut available,
                &mut total,
                std::ptr::null_mut(),
            )
        },
        0
    );
    const MIB: u64 = 1024 * 1024;
    assert!(
        (MIB..=12 * MIB).contains(&available) && total <= 128 * MIB,
        "requires a small dedicated volume with 1–12 MiB available"
    );

    let directory = tempfile::tempdir_in(&parent).unwrap();
    let client = std::env::var_os("KEELUNE_KEEPASSXC_CLI")
        .expect("set KEELUNE_KEEPASSXC_CLI to verify the recovered vault independently");
    let capacity_probe = tempfile::NamedTempFile::new_in(directory.path()).unwrap();
    let name = "synthetic.kdbx";
    let path = directory.path().join(name);
    let mut database = keepass::db::Database::new();
    database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    database
        .save(
            &mut std::fs::File::create(&path).unwrap(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
    let transaction = open_transaction(&path, publish_transaction_probe).unwrap();
    let original = transaction.read_snapshot(name).unwrap();
    let candidate = disk_full_candidate(database);
    assert_eq!(
        transaction.commit(name, &candidate, Some(original.version)),
        Err(StorageError::Unavailable)
    );
    use std::io::Write;
    let error = capacity_probe
        .as_file()
        .write_all(&candidate[..16 * MIB as usize])
        .unwrap_err();
    assert!(
        matches!(error.raw_os_error(), Some(39 | 112)),
        "expected a native disk-full error, got {error}"
    );
    capacity_probe.close().unwrap();
    drop(transaction);
    let transaction = open_transaction(&path, publish_transaction_probe).unwrap();
    assert_eq!(transaction.recover(name).unwrap(), Recovery::Aborted);
    let recovered = transaction.read_snapshot(name).unwrap();
    assert_eq!(recovered.bytes, original.bytes);
    vault_application::CoreHost::default()
        .unlock(
            &vault_kdbx::EditableKdbxCodec,
            &recovered.bytes,
            "fixture-only",
        )
        .unwrap();
    run_windows_keepassxc(&client, "db-info", &path, &[]);
}

#[cfg(all(test, windows))]
fn disk_full_candidate(mut database: keepass::db::Database) -> Vec<u8> {
    const MIB: usize = 1024 * 1024;
    let mut attachment = vec![0; 24 * MIB];
    let mut pattern = 1u32;
    for chunk in attachment.chunks_exact_mut(4) {
        pattern ^= pattern << 13;
        pattern ^= pattern >> 17;
        pattern ^= pattern << 5;
        chunk.copy_from_slice(&pattern.to_le_bytes());
    }
    database
        .root_mut()
        .add_entry()
        .add_attachment("synthetic.bin", keepass::db::Value::Unprotected(attachment));
    let mut candidate = Vec::new();
    database
        .save(
            &mut candidate,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
    assert!(
        candidate.len() > 16 * MIB
            && candidate.len() <= vault_application::storage::MAX_SNAPSHOT_BYTES
    );
    candidate
}

#[cfg(all(test, windows))]
#[test]
fn windows_disk_full_candidate_is_a_valid_vault() {
    let mut database = keepass::db::Database::new();
    database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    let candidate = disk_full_candidate(database);
    vault_application::CoreHost::default()
        .unlock(&vault_kdbx::EditableKdbxCodec, &candidate, "fixture-only")
        .unwrap();
}

#[cfg(all(test, windows))]
#[test]
fn windows_transaction_requires_a_conditional_publisher() {
    use vault_application::storage::{ConditionalReplace, StorageError};
    use vault_storage::windows_transaction::Recovery;
    let directory = tempfile::tempdir().unwrap();
    let name = "synthetic.kdbx";
    let path = directory.path().join(name);
    std::fs::write(&path, b"original").unwrap();
    let transaction = open_transaction(&path, |mutation| mutation.execute()).unwrap();
    assert_eq!(
        transaction.capabilities().conditional_replace,
        ConditionalReplace::Unsupported
    );
    let base = transaction.read_snapshot(name).unwrap();
    assert_eq!(
        transaction.commit(name, b"candidate", Some(base.version)),
        Err(StorageError::CommitUncertain)
    );
    assert_eq!(std::fs::read(&path).unwrap(), b"original");
    assert_eq!(transaction.recover(name).unwrap(), Recovery::Aborted);
}

#[cfg(all(test, windows))]
#[test]
fn windows_transaction_preserves_an_external_write_after_the_final_read() {
    for change in [
        LateChange::Rewrite,
        LateChange::Replace,
        LateChange::RestoreModifiedTime,
        LateChange::Candidate,
        LateChange::MoveAway,
    ] {
        assert_transaction_preserves_late_change(change);
    }
}

#[cfg(all(test, windows))]
fn persisted_windows_recent(path: &std::path::Path) -> String {
    use crate::api;
    use futures::executor::block_on;
    use std::cell::RefCell;

    let store = tempfile::tempdir().unwrap();
    let store = store.path().to_str().unwrap().to_owned();
    crate::recent_vaults::remember(
        store.as_ref(),
        api::BridgeRecentVault {
            reference: path.canonicalize().unwrap().to_str().unwrap().to_owned(),
            filename: path.file_name().unwrap().to_str().unwrap().to_owned(),
            directory: None,
            title: None,
            format: None,
            read_only: false,
        },
    )
    .unwrap();
    let records = crate::recent_vaults::read(store.as_ref(), None)
        .unwrap()
        .unwrap();
    let selected = RefCell::new(None);
    let outcome = block_on(api::run_recent_startup(
        || Box::pin(async { Some(true) }),
        || {
            let references = records
                .iter()
                .map(|record| record.reference.clone())
                .collect();
            Box::pin(async move { Some(references) })
        },
        |reference| {
            selected.replace(Some(reference));
            Box::pin(async { true })
        },
        || Box::pin(async { true }),
    ));
    assert!(matches!(outcome, api::BridgeRecentStartupOutcome::Complete));
    selected.into_inner().unwrap()
}

#[cfg(all(test, windows))]
#[test]
fn windows_publication_never_overwrites_a_file_created_in_the_rename_gap() {
    use vault_application::storage::StorageError;
    let directory = tempfile::tempdir().unwrap();
    let name = "synthetic.kdbx";
    let path = directory.path().join(name);
    std::fs::write(&path, b"original").unwrap();
    let transaction = open_transaction(&path, |mutation| {
        publish(
            mutation,
            |action| action(),
            |point| {
                if point == "OriginalDisplaced" {
                    use std::io::Write;
                    std::fs::OpenOptions::new()
                        .write(true)
                        .create_new(true)
                        .open(&path)?
                        .write_all(b"external")?;
                }
                Ok(())
            },
        )
    })
    .unwrap();
    let base = transaction.read_snapshot(name).unwrap();
    assert_eq!(
        transaction.commit(name, b"candidate", Some(base.version)),
        Err(StorageError::ExternalModification)
    );
    assert_eq!(std::fs::read(&path).unwrap(), b"external");
    use sha2::{Digest, Sha256};
    let key: String = Sha256::digest(name.as_bytes())
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect();
    let backup = directory
        .path()
        .join(format!(".keeplune-backup-{key}.kdbx"));
    let displaced =
        vault_storage::windows_transaction::windows_transaction_artifact(&path, "restore").unwrap();
    assert_eq!(std::fs::read(&backup).unwrap(), b"original");
    assert_eq!(std::fs::read(&displaced).unwrap(), b"original");
    assert_eq!(transaction.recover(name), Err(StorageError::Conflict));
    std::fs::remove_file(&path).unwrap();
    std::fs::remove_file(&displaced).unwrap();
    assert_eq!(
        vault_storage::windows_transaction::restore_displaced_name(
            &path,
            windows_publication::transaction_file_stamp,
        ),
        Err(StorageError::RecoveryRequired)
    );
    assert!(!path.exists());
    // A byte-identical copy does not prove the original file was displaced.
    std::fs::copy(&backup, &displaced).unwrap();
    assert_eq!(
        vault_storage::windows_transaction::restore_displaced_name(
            &path,
            windows_publication::transaction_file_stamp,
        ),
        Err(StorageError::Conflict)
    );
    assert!(!path.exists());
    assert_eq!(std::fs::read(&backup).unwrap(), b"original");
}

#[cfg(all(test, windows))]
enum LateChange {
    Rewrite,
    Replace,
    RestoreModifiedTime,
    Candidate,
    MoveAway,
}

#[cfg(all(test, windows))]
fn assert_transaction_preserves_late_change(change: LateChange) {
    let directory = tempfile::tempdir().unwrap();
    let name = "synthetic.kdbx";
    let path = directory.path().join(name);
    std::fs::write(&path, b"original").unwrap();
    let recent = matches!(change, LateChange::MoveAway).then(|| persisted_windows_recent(&path));
    let moved = directory.path().join("externally-moved.kdbx");
    let external: &[u8] = match change {
        LateChange::Rewrite => b"external",
        _ => b"original",
    };
    let transaction = open_transaction(&path, |mutation| {
        let Some(replacement) = mutation.replacement() else {
            return mutation.execute();
        };
        {
            use sha2::{Digest, Sha256};
            assert_eq!(
                replacement.original_hash,
                <[u8; 32]>::from(Sha256::digest(b"original"))
            );
            match change {
                LateChange::Replace => {
                    let copy = directory.path().join("external-copy.kdbx");
                    std::fs::write(&copy, external)?;
                    std::fs::rename(&copy, &path)?;
                }
                LateChange::Rewrite => std::fs::write(&path, external)?,
                LateChange::MoveAway => std::fs::rename(&path, &moved)?,
                LateChange::Candidate => std::fs::write(replacement.from, b"foreign candidate")?,
                LateChange::RestoreModifiedTime => {
                    let modified = std::fs::metadata(&path)?.modified()?;
                    std::thread::sleep(std::time::Duration::from_millis(25));
                    std::fs::write(&path, external)?;
                    std::fs::OpenOptions::new()
                        .write(true)
                        .open(&path)?
                        .set_times(std::fs::FileTimes::new().set_modified(modified))?;
                    assert_eq!(std::fs::metadata(&path)?.modified()?, modified);
                }
            }
        }
        transactional_replace_probe(replacement, |action| action())
    })
    .unwrap();
    let base = transaction.read_snapshot(name).unwrap();
    let result = transaction.commit(name, b"candidate", Some(base.version));
    if let Some(reference) = recent {
        assert!(!path.exists(), "publication recreated the moved target");
        assert_eq!(std::fs::read(&moved).unwrap(), external);
        let host = crate::api::create_document_host().unwrap();
        let opened = crate::api::open_document_source(host, reference);
        crate::api::close_document_host(host).unwrap();
        assert_eq!(opened, Err(Error::RecoveryRequired));
        assert!(!path.exists(), "recent reopen recreated the moved target");
        assert_eq!(std::fs::read(&moved).unwrap(), external);
    } else {
        assert_eq!(
            std::fs::read(&path).unwrap(),
            external,
            "late external write was lost"
        );
    }
    assert_eq!(
        result,
        Err(if matches!(change, LateChange::Candidate) {
            vault_application::storage::StorageError::CommitUncertain
        } else {
            vault_application::storage::StorageError::ExternalModification
        })
    );
}

#[cfg(all(test, windows))]
#[test]
fn windows_shared_transaction_detects_replacement_and_publishes() {
    use vault_application::storage::StorageError;
    let checkpoint = |phase: &str| {
        use std::io::Write;
        // Direct stderr survives a test-thread abort; record phase names only.
        let _ = writeln!(std::io::stderr(), "windows-transaction-regression:{phase}");
    };
    checkpoint("start");
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("synthetic.kdbx");
    let name = "synthetic.kdbx";
    let other = tempfile::tempdir().unwrap();
    let junction = directory.path().join("redirected");
    {
        use std::os::windows::process::CommandExt;
        use std::process::{Command, Stdio};
        assert!(
            Command::new("cmd.exe")
                .args(["/D", "/C", "mklink", "/J"])
                .arg(&junction)
                .arg(other.path())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .creation_flags(0x08000000)
                .status()
                .unwrap()
                .success()
        );
    }
    let redirected = open_transaction(&junction.join(name), |mutation| mutation.execute());
    assert!(matches!(redirected, Err(StorageError::Conflict)));
    assert_eq!(other.path().read_dir().unwrap().count(), 0);
    const ENTRY: &str = "Synthetic existing entry";
    const ATTACHMENT: &str = "synthetic.bin";
    const CONTENT: &[u8] = &[7, 0, 255, 42];
    const EDITED: &str = "Synthetic recovered edit";
    use keepass::config::{DatabaseConfig, KdfConfig, OuterCipherConfig};
    let fixture = |title: &str, kdf, cipher| {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = kdf;
        db.config.outer_cipher_config = cipher;
        db.meta.database_name = Some(title.into());
        {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected("Title", ENTRY);
            entry.add_attachment(
                ATTACHMENT,
                keepass::db::Value::Unprotected(CONTENT.to_vec()),
            );
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        bytes
    };
    let aes_kdf = KdfConfig::Aes { rounds: 10 };
    let KdfConfig::Argon2 { version, .. } = DatabaseConfig::default().kdf_config else {
        panic!("unexpected synthetic default KDF");
    };
    let first = fixture(
        "Synthetic original",
        aes_kdf.clone(),
        OuterCipherConfig::AES256,
    );
    let candidate = fixture("Synthetic candidate", aes_kdf, OuterCipherConfig::ChaCha20);
    let next = fixture(
        "Synthetic next",
        KdfConfig::Argon2id {
            memory: 65536,
            iterations: 1,
            parallelism: 1,
            version,
        },
        OuterCipherConfig::ChaCha20,
    );
    let external = fixture(
        "Synthetic external replacement",
        KdfConfig::Argon2 {
            memory: 65536,
            iterations: 1,
            parallelism: 1,
            version,
        },
        OuterCipherConfig::AES256,
    );
    let client = std::env::var_os("KEELUNE_KEEPASSXC_CLI");
    let run_client = |command: &str, target: &std::path::Path, tail: &[&str]| {
        run_windows_keepassxc(client.as_deref().unwrap(), command, target, tail);
    };
    std::fs::write(&path, first).unwrap();
    let _gate = crate::ABI_TEST_GATE.lock().unwrap();
    let owner = crate::api::create_document_host().unwrap();
    let editor = crate::hosts().get(owner).unwrap();
    let publication = std::sync::Arc::new(windows_save_scope::ActivePublication::default());
    let revoke_before_commit = std::sync::atomic::AtomicBool::new(false);
    use std::sync::atomic::Ordering;
    let publish = |mutation: vault_storage::windows_transaction::NamespaceMutation<'_>| {
        let ticket = publication.current()?;
        if let Some((host, ticket)) = ticket {
            return windows_publication::publish_save(
                mutation,
                &host,
                ticket,
                || {
                    if revoke_before_commit.swap(false, Ordering::SeqCst) {
                        host.lock_sessions().unwrap();
                    }
                },
                park_transaction_probe_at,
            );
        }
        publish_transaction_probe(mutation)
    };
    checkpoint("fixtures-ready");
    let transaction = open_transaction(&path, publish).unwrap();
    let original = transaction.read_snapshot(name).unwrap();
    let directory_lock = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open(directory.path().join(".keeplune-transaction.lock"))
        .unwrap();
    directory_lock.lock().unwrap();
    assert_eq!(
        transaction.commit(name, &candidate, Some(original.version)),
        Err(StorageError::Conflict)
    );
    let alias_name = "SYNTHETIC.KDBX";
    let alias_path = directory.path().join(alias_name);
    if alias_path.exists() {
        let alias = open_transaction(&alias_path, |mutation| mutation.execute()).unwrap();
        assert_eq!(
            alias.read_snapshot(alias_name).map(|_| ()),
            Err(StorageError::Conflict)
        );
    }
    assert_eq!(std::fs::read(&path).unwrap(), original.bytes);
    drop(directory_lock);
    let modified = std::fs::metadata(&path).unwrap().modified().unwrap();
    std::thread::sleep(std::time::Duration::from_millis(25));
    std::fs::write(&path, &original.bytes).unwrap();
    std::fs::OpenOptions::new()
        .write(true)
        .open(&path)
        .unwrap()
        .set_times(std::fs::FileTimes::new().set_modified(modified))
        .unwrap();
    assert_eq!(
        std::fs::metadata(&path).unwrap().modified().unwrap(),
        modified
    );
    assert_eq!(
        transaction.commit(name, &candidate, Some(original.version)),
        Err(StorageError::ExternalModification)
    );
    checkpoint("stamp-change-rejected");
    let original = transaction.read_snapshot(name).unwrap();
    let moved = directory.path().join("previous.kdbx");
    std::fs::rename(&path, &moved).unwrap();
    std::fs::copy(&moved, &path).unwrap();
    assert!(matches!(
        transaction.commit(name, &candidate, Some(original.version)),
        Err(StorageError::ExternalModification)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), original.bytes);
    checkpoint("replacement-rejected");
    let current = transaction.read_snapshot(name).unwrap();
    let external_reader = open_regular_document(path.to_str().unwrap()).unwrap();
    assert_eq!(
        transaction.commit(name, &candidate, Some(current.version)),
        Err(StorageError::CommitUncertain)
    );
    assert_eq!(std::fs::read(&path).unwrap(), current.bytes);
    drop(external_reader);
    assert_eq!(
        transaction.recover(name).unwrap(),
        vault_storage::windows_transaction::Recovery::Aborted
    );
    let current = transaction.read_snapshot(name).unwrap();
    transaction
        .commit(name, &candidate, Some(current.version))
        .unwrap();
    assert_eq!(transaction.read_snapshot(name).unwrap().bytes, candidate);

    checkpoint("initial-publication-complete");
    use vault_storage::windows_transaction::{Recovery, Stage};
    let recovery = vault_storage::windows_recovery::WindowsRecoveryStore {
        directory: directory.path(),
    };
    let prepare_edit =
        |base: &vault_application::storage::EncryptedSnapshot, recovery_id, update_existing| {
            let source = open(owner, path.to_str().unwrap()).unwrap();
            let canonical = path.canonicalize().unwrap();
            let token = editor
                .unlock_source(
                    &vault_kdbx::EditableKdbxCodec,
                    source,
                    vault_application::UnlockCredentials {
                        password: Some("fixture-only"),
                        keyfile: None,
                    },
                )
                .unwrap();
            let (binding, authorized) = windows_save_scope::bind_selected_editing(
                owner,
                token,
                source,
                &canonical,
                &*transaction,
                None,
            )
            .unwrap();
            assert_eq!(authorized.version, base.version);
            assert_eq!(authorized.bytes, base.bytes);
            let fields = [vault_domain::FieldEdit {
                name: "Title".into(),
                value: EDITED.into(),
                protected: None,
                remove: false,
            }];
            let plan = if update_existing {
                let results = editor.search(token, ENTRY, 0, 10).unwrap();
                editor
                    .edit_prepare_recoverable(
                        token,
                        binding,
                        &results.entries[0].id,
                        &fields,
                        recovery_id,
                        &recovery,
                    )
                    .unwrap()
            } else {
                editor
                    .create_entry_recoverable_revision(
                        token,
                        binding,
                        vault_domain::VaultMutation::CreateEntry {
                            group: None,
                            fields: &fields,
                            tags: &[],
                            attachments: &[],
                        },
                        recovery_id,
                        &recovery,
                        0,
                    )
                    .unwrap()
                    .0
            };
            (plan, token, binding, source)
        };
    let base = transaction.read_snapshot(name).unwrap();
    use vault_application::save::RecoveryId;
    let (plan, _, _, _) = prepare_edit(&base, RecoveryId::new([41; 32]).unwrap(), false);
    let mut active = None;
    assert!(matches!(
        transaction.commit_with_hook(name, plan.encrypted(), Some(base.version), &mut |stage| {
            if stage == Stage::BeforePublish {
                editor.save_begin(plan.ticket).unwrap();
                active = Some(publication.begin(&editor, plan.ticket).unwrap());
                std::thread::scope(|scope| {
                    scope
                        .spawn(|| {
                            assert_eq!(
                                publication.current().err().unwrap().kind(),
                                std::io::ErrorKind::PermissionDenied,
                            );
                        })
                        .join()
                        .unwrap();
                });
                revoke_before_commit.store(true, Ordering::SeqCst);
            }
            Ok(())
        }),
        Err(StorageError::CommitUncertain)
    ));
    assert!(!revoke_before_commit.load(Ordering::SeqCst));
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    drop(active);
    assert_eq!(transaction.recover(name).unwrap(), Recovery::Aborted);

    checkpoint("crash-recovery-start");
    for (point, outcome, published) in [
        ("PartialTemp", Recovery::Aborted, false),
        ("TempSynced", Recovery::Aborted, false),
        ("BackupSynced", Recovery::Aborted, false),
        ("IntentSynced", Recovery::Aborted, false),
        ("BeforePublish", Recovery::Aborted, false),
        ("NativeFilesVerified", Recovery::Aborted, false),
        ("BeforeNativeCommit", Recovery::Aborted, false),
        ("OriginalDisplaced", Recovery::Aborted, false),
        ("AfterNativeCommit", Recovery::Published, true),
        ("Published", Recovery::Published, true),
        ("DirectorySynced", Recovery::Published, true),
        ("Cleaned", Recovery::Clean, true),
    ] {
        let base = transaction.read_snapshot(name).unwrap();
        let recent = (point == "OriginalDisplaced").then(|| persisted_windows_recent(&path));
        let staged = if base.bytes == candidate {
            &next
        } else {
            &candidate
        };
        std::fs::write(directory.path().join("candidate.kdbx"), staged).unwrap();
        use std::{
            io::{BufRead, BufReader},
            os::windows::process::CommandExt,
            process::{Command, Stdio},
            sync::mpsc,
            time::Duration,
        };
        let mut child = Command::new(std::env::current_exe().unwrap())
            .args([
                "--ignored",
                "--exact",
                "--nocapture",
                "document_entry::windows_shared_transaction_child",
            ])
            .env("KEELUNE_TRANSACTION_TEST_DIR", directory.path())
            .env("KEELUNE_TRANSACTION_TEST_POINT", point)
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .creation_flags(0x08000000)
            .spawn()
            .unwrap();
        let output = child.stdout.take().unwrap();
        let marker = format!("keelune-checkpoint:{point}");
        let (send, receive) = mpsc::channel();
        let reader = std::thread::spawn(move || {
            let reached = BufReader::new(output)
                .lines()
                .map_while(Result::ok)
                .any(|line| line == marker);
            let _ = send.send(reached);
        });
        let reached = receive.recv_timeout(Duration::from_secs(10));
        let replacement = directory.path().join("external-replacement.kdbx");
        let native_files_locked = point == "NativeFilesVerified" && reached == Ok(true);
        let staged_path =
            vault_storage::windows_transaction::windows_transaction_artifact(&path, "new").unwrap();
        let external_open = native_files_locked.then(|| {
            [&path, &staged_path].map(|file| std::fs::OpenOptions::new().write(true).open(file))
        });
        let external_rename = native_files_locked.then(|| {
            std::fs::write(&replacement, &external).map(|()| std::fs::rename(&replacement, &path))
        });
        let terminated = child.kill();
        let status = child.wait().unwrap();
        reader.join().unwrap();
        assert_eq!(reached, Ok(true), "checkpoint {point:?}");
        if let Some([original, candidate]) = external_open {
            assert!(
                original.is_err(),
                "native transaction did not isolate the verified original"
            );
            assert!(
                candidate.is_err(),
                "native transaction did not isolate the verified candidate"
            );
        }
        if let Some(result) = external_rename {
            assert!(
                result.unwrap().is_err(),
                "external rename replaced the verified original"
            );
            assert_eq!(std::fs::read(&replacement).unwrap(), external);
            std::fs::remove_file(&replacement).unwrap();
        }
        terminated.unwrap();
        assert!(!status.success(), "checkpoint {point:?}");
        if let Some(reference) = recent {
            assert!(!path.exists());
            let other = directory.path().join("different.kdbx");
            assert!(matches!(
                vault_storage::windows_transaction::restore_displaced_name(
                    &other,
                    windows_publication::transaction_file_stamp,
                ),
                Err(StorageError::NotFound)
            ));
            assert!(!other.exists());
            std::fs::write(&other, &base.bytes).unwrap();
            let sibling = open_transaction(&other, publish_transaction_probe).unwrap();
            assert_eq!(sibling.recover("different.kdbx").unwrap(), Recovery::Clean);
            let other_base = sibling.read_snapshot("different.kdbx").unwrap();
            assert_eq!(other_base.bytes, base.bytes);
            sibling
                .commit("different.kdbx", staged, Some(other_base.version))
                .unwrap();
            assert_eq!(std::fs::read(&other).unwrap().as_slice(), staged.as_slice());
            assert!(!path.exists());
            let host = crate::api::create_document_host().unwrap();
            let source = crate::api::open_document_source(host, reference).unwrap();
            crate::api::adopt_vault_source(host, source, None).unwrap();
            let attempt = crate::api::prepare_unlock_attempt(host, source).unwrap();
            let result =
                crate::api::unlock_vault(host, source, "fixture-only".to_owned(), false, attempt);
            crate::api::close_document_host(host).unwrap();
            assert!(result.unwrap().session_handle != 0);
            assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
        }
        assert_eq!(
            transaction.recover(name).unwrap(),
            outcome,
            "checkpoint {point:?}"
        );
        let expected = if published { staged } else { &base.bytes };
        assert_eq!(
            &transaction.read_snapshot(name).unwrap().bytes,
            expected,
            "checkpoint {point:?}"
        );
        assert_eq!(transaction.recover(name).unwrap(), Recovery::Clean);
        assert!(
            !vault_storage::windows_transaction::windows_transaction_artifact(&path, "restore")
                .unwrap()
                .exists()
        );
        if client.is_some() {
            run_client("db-info", &path, &[]);
        }
    }

    checkpoint("crash-recovery-complete");
    let base = transaction.read_snapshot(name).unwrap();
    let mut protected_reader = None;
    assert_eq!(
        transaction.commit_with_hook(name, &external, Some(base.version), &mut |stage| {
            if stage == Stage::BeforePublish {
                use std::os::windows::fs::OpenOptionsExt;
                protected_reader = Some(
                    std::fs::OpenOptions::new()
                        .read(true)
                        .share_mode(1)
                        .open(&path)?,
                );
            }
            Ok(())
        }),
        Err(StorageError::CommitUncertain)
    );
    assert!(protected_reader.is_some());
    drop(protected_reader);
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    assert_eq!(transaction.recover(name).unwrap(), Recovery::Aborted);
    assert_eq!(transaction.recover(name).unwrap(), Recovery::Clean);

    let base = transaction.read_snapshot(name).unwrap();
    let mut external_bytes = None;
    assert!(matches!(
        transaction.commit_with_hook(name, &candidate, Some(base.version), &mut |stage| {
            if stage == Stage::BeforePublish {
                if client.is_some() {
                    run_client("add", &path, &["Synthetic late external write"]);
                } else {
                    std::fs::write(&path, &external)?;
                }
                external_bytes = Some(std::fs::read(&path)?);
            }
            Ok(())
        }),
        Err(StorageError::ExternalModification)
    ));
    let external_bytes = external_bytes.unwrap();
    assert_ne!(external_bytes, base.bytes);
    assert!(matches!(
        transaction.recover(name),
        Err(StorageError::Conflict)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), external_bytes);
    std::fs::remove_file(&path).unwrap();
    let restore_race = open_transaction(&path, |mutation| {
        if mutation.links_to(&path) {
            std::fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&path)?;
        }
        mutation.execute()
    })
    .unwrap();
    assert!(matches!(
        restore_race.recover(name),
        Err(StorageError::Conflict)
    ));
    assert_eq!(std::fs::metadata(&path).unwrap().len(), 0);
    std::fs::remove_file(&path).unwrap();
    assert_eq!(transaction.recover(name).unwrap(), Recovery::RestoredBackup);
    assert_eq!(transaction.read_snapshot(name).unwrap().bytes, base.bytes);
    assert_eq!(transaction.recover(name).unwrap(), Recovery::Clean);
    let base = transaction.read_snapshot(name).unwrap();
    let canonical = path.canonicalize().unwrap();
    let recovery_id = crate::windows_recovery::recovery_id_for_checked_path(&canonical).unwrap();
    checkpoint("recovery-edit-prepare");
    let (plan, token, binding, source) = prepare_edit(&base, recovery_id, true);
    editor.save_cancel_prepared(plan.ticket).unwrap();
    let recovery_directory = vault_storage::windows_recovery::RecoveryDirectory {
        directory: directory.path(),
        id: recovery_id,
    };
    let backup_root = directory.path().join("backups");
    crate::backup_location::save(
        directory.path(),
        backup_root.to_str().unwrap().as_bytes(),
        false,
    )
    .unwrap();
    let selected_backup = || {
        let selected = crate::windows_backup_port::snapshot(directory.path())?;
        let selected_path = std::path::PathBuf::from(&selected.path);
        assert!(!selected.is_default);
        assert_eq!(selected_path, backup_root);
        if !selected.available {
            return Err(crate::Status::StorageUnavailable);
        }
        Ok(selected_path)
    };
    let flow = crate::safe_save_flow::SaveFlow {
        host: &editor,
        token,
        binding,
        authority: editor.save_status(binding).unwrap().authority,
        revision: 1,
        initially_clean: false,
        automatic_backup: true,
    };
    let read = || Ok((transaction.read_snapshot(name).unwrap(), ()));
    assert!(matches!(
        flow.run(
            || Ok((
                vault_application::storage::EncryptedSnapshot {
                    bytes: external.clone(),
                    version: base.version,
                },
                ()
            )),
            |_| Ok(()),
            |_, _| panic!("external ciphertext reached backup"),
            || panic!("external ciphertext reached publication"),
        ),
        Err(crate::Status::ExternalModification)
    ));
    assert!(matches!(
        flow.run(
            read,
            |_| Ok(()),
            |_, _| selected_backup().map(|_| ()),
            || panic!("backup failure reached publication")
        ),
        Err(crate::Status::StorageUnavailable)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    assert!(!directory.path().join("Backups").exists());
    std::fs::create_dir(&backup_root).unwrap();
    let read_draft = || {
        vault_application::save::RecoveryBlob::read(&recovery_directory, &recovery_id.file_name())
            .map(|(draft, _)| draft)
            .map_err(|_| crate::Status::RecoveryRequired)
    };
    let fingerprint = read_draft().unwrap().fingerprint();
    let phase = crate::safe_save_flow::commit_recovery(
        &editor,
        token,
        binding,
        Some(1),
        transaction.read_snapshot(name).unwrap(),
        read_draft,
        |_, encrypted, version| {
            transaction.commit_with_hook(name, encrypted, Some(version), &mut |stage| {
                if stage == Stage::PartialTemp {
                    const ERROR_DISK_FULL: i32 = 112;
                    return Err(std::io::Error::from_raw_os_error(ERROR_DISK_FULL));
                }
                Ok(())
            })?;
            panic!("injected disk-full error did not stop publication");
        },
    )
    .unwrap();
    assert_eq!(phase, vault_application::save::SavePhase::RecoveryRequired);
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);
    if client.is_some() {
        run_client("show", &path, &[ENTRY]);
    }
    checkpoint("recovery-restaging");
    let transaction = windows_save_scope::open_save_transaction(&path, &publication).unwrap();
    let registration = windows_save_scope::register_restore(
        owner,
        source,
        canonical.clone(),
        directory.path().to_owned(),
        directory.path().to_owned(),
        publication.clone(),
        transaction.clone(),
    )
    .unwrap();
    let interrupted = editor.save_status(binding).unwrap();
    assert!(interrupted.attempt.is_some());
    let renewed = windows_save_scope::authorize_editing(
        owner,
        source,
        registration,
        token,
        interrupted.revision,
        Some((binding, interrupted.authority)),
    )
    .unwrap();
    assert_eq!(renewed.writer, binding);
    assert_ne!(renewed.authority, interrupted.authority);
    assert_eq!(renewed.revision, interrupted.revision);
    assert!(editor.save_status(binding).unwrap().attempt.is_none());
    assert_eq!(transaction.read_snapshot(name).unwrap().bytes, base.bytes);
    assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);
    #[cfg(feature = "windows-local-write")]
    {
        windows_save_scope::close_restore_registration(owner, registration).unwrap();
        let dirty = editor.save_status(binding).unwrap();
        assert_eq!(dirty.revision, interrupted.revision);
        assert_eq!(dirty.saved_revision, interrupted.saved_revision);
        assert!(matches!(
            windows_save_scope::request_for_session(owner, token),
            Err(crate::Status::InvalidHandle)
        ));
        assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);

        let registration = windows_save_scope::register_restore(
            owner,
            source,
            canonical.clone(),
            directory.path().to_owned(),
            directory.path().to_owned(),
            publication.clone(),
            transaction.clone(),
        )
        .unwrap();
        let retry = windows_save_scope::authorize_editing(
            owner,
            source,
            registration,
            token,
            dirty.revision,
            Some((binding, dirty.authority)),
        )
        .unwrap();
        assert_eq!(retry.writer, binding);
        assert_eq!(retry.revision, dirty.revision);
        assert_eq!(retry.saved_revision, dirty.saved_revision);
        assert_ne!(retry.authority, renewed.authority);
        windows_save_scope::close_restore_registration(owner, registration).unwrap();
    }
    let probe = open_transaction(&path, publish_transaction_probe).unwrap();
    assert!(
        probe
            .commit_with_hook(
                name,
                plan.encrypted(),
                Some(probe.read_snapshot(name).unwrap().version),
                &mut |stage| {
                    if stage == Stage::BeforePublish {
                        return Err(std::io::Error::other(
                            "synthetic interruption with durable intent",
                        ));
                    }
                    Ok(())
                },
            )
            .is_err()
    );
    let cold_intent =
        vault_storage::windows_transaction::windows_transaction_artifact(&path, "intent").unwrap();
    let pending_intent = std::fs::read(&cold_intent).unwrap();
    crate::api::close_document_host(owner).unwrap();
    checkpoint("cold-reopen");
    let restart_owner = crate::api::create_document_host().unwrap();
    let restored_host = crate::hosts().get(restart_owner).unwrap();
    let source = open(restart_owner, path.to_str().unwrap()).unwrap();
    let canonical = path.canonicalize().unwrap();
    assert!(matches!(
        observe_selected_transaction(restart_owner, source, &canonical, transaction.as_ref()),
        Err(StorageError::RecoveryRequired)
    ));
    let root = directory.path().to_str().unwrap().as_bytes();
    let original_path = path.to_str().unwrap().as_bytes();
    let register_recovery_read = |source| {
        let mut registration = 0;
        assert_eq!(
            unsafe {
                crate::windows_recovery::kl_windows_recovery_read_scope_register(
                    restart_owner,
                    source,
                    root.as_ptr(),
                    root.len(),
                    original_path.as_ptr(),
                    original_path.len(),
                    &mut registration,
                )
            },
            0
        );
        registration
    };
    let mismatched_source = open(restart_owner, path.to_str().unwrap()).unwrap();
    let stale_restore = windows_save_scope::register_restore(
        restart_owner,
        mismatched_source,
        canonical.clone(),
        directory.path().to_owned(),
        directory.path().to_owned(),
        publication.clone(),
        transaction.clone(),
    )
    .unwrap();
    let mismatched_read = restored_host.source_read_begin(mismatched_source).unwrap();
    assert_ne!(base.bytes, next);
    super::publish_kdbx_source(&restored_host, mismatched_read, &next).unwrap();
    assert!(matches!(
        crate::api::restore_vault(
            restart_owner,
            mismatched_source,
            stale_restore,
            "fixture-only".into(),
        ),
        Err(crate::api::BridgeRecoveryUnlockError::StaleEpoch)
    ));
    let mismatched_registration = register_recovery_read(mismatched_source);
    assert!(matches!(
        crate::api::query_recovery_state(restart_owner, mismatched_source, mismatched_registration),
        Err(crate::api::BridgeRecoveryStateError::Conflict)
    ));
    assert_eq!(crate::kl_source_revoke(restart_owner, mismatched_source), 0);
    let registration = register_recovery_read(source);
    let inspected = crate::api::query_recovery_state(restart_owner, source, registration).unwrap();
    assert!(matches!(
        inspected.disposition,
        crate::api::BridgeRecoveryDisposition::Unsaved
    ));
    assert_eq!(
        crate::windows_recovery::kl_recovery_read_scope_unregister(restart_owner, registration),
        0
    );
    #[cfg(feature = "windows-local-write")]
    {
        let registration = std::sync::Arc::new(std::sync::atomic::AtomicU64::new(0));
        let close_before_removal = registration.clone();
        let active_publication = publication.clone();
        let closing_transaction = vault_storage::windows_transaction::open_transaction(
            &path,
            windows_publication::transaction_file_stamp,
            move |mutation| {
                if mutation.is_removal() {
                    let id = close_before_removal.swap(0, Ordering::SeqCst);
                    if id != 0 {
                        windows_save_scope::close_restore_registration(restart_owner, id).unwrap();
                    }
                }
                windows_save_scope::publish_active_save(mutation, &active_publication, |_| Ok(()))
            },
        )
        .unwrap();
        let id = windows_save_scope::register_restore(
            restart_owner,
            source,
            canonical.clone(),
            directory.path().to_owned(),
            directory.path().to_owned(),
            publication.clone(),
            closing_transaction.into(),
        )
        .unwrap();
        registration.store(id, Ordering::SeqCst);
        assert!(matches!(
            crate::api::restore_vault(restart_owner, source, id, "fixture-only".into()),
            Err(crate::api::BridgeRecoveryUnlockError::StorageUnavailable)
        ));
        assert_eq!(registration.load(Ordering::SeqCst), 0);
        assert!(restored_host.host_snapshot().unwrap().sessions.is_empty());
        assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
        assert_eq!(std::fs::read(&cold_intent).unwrap(), pending_intent);
        assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);
    }
    let register = || {
        windows_save_scope::register_restore(
            restart_owner,
            source,
            canonical.clone(),
            directory.path().to_owned(),
            directory.path().to_owned(),
            publication.clone(),
            transaction.clone(),
        )
        .unwrap()
    };
    let restore_registration = register();
    let restore = |password: &str| {
        crate::api::restore_vault(
            restart_owner,
            source,
            restore_registration,
            password.to_owned(),
        )
    };
    assert!(matches!(
        restore("wrong-synthetic"),
        Err(crate::api::BridgeRecoveryUnlockError::AuthenticationFailed)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);
    assert_eq!(std::fs::read(&cold_intent).unwrap(), pending_intent);
    let abandoned = restore("fixture-only").unwrap();
    assert!(!cold_intent.exists());
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    crate::api::abandon_recovery_unlock(
        restart_owner,
        abandoned.session_handle,
        abandoned.epoch,
        abandoned.writer,
    )
    .unwrap();
    assert!(
        restored_host
            .session_revision(vault_application::SessionToken {
                handle: abandoned.session_handle,
                epoch: abandoned.epoch,
            })
            .is_err()
    );
    assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);
    let pending_registration = register();
    let pending = crate::api::restore_vault(
        restart_owner,
        source,
        pending_registration,
        "fixture-only".into(),
    )
    .unwrap();
    assert_eq!(crate::kl_host_lock_sessions(restart_owner), 0);
    assert!(restored_host.save_status(pending.writer).is_err());
    assert!(crate::unlock_handoff::claim_recovery(&pending).is_err());
    assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);

    let restore_registration = register();
    let restored = crate::api::restore_vault(
        restart_owner,
        source,
        restore_registration,
        "fixture-only".into(),
    )
    .unwrap();
    assert_eq!(restored.registration, restore_registration);
    let mut forged = restored.clone();
    forged.epoch = 0;
    assert!(matches!(
        crate::unlock_handoff::claim_recovery(&forged),
        Err(Error::StaleEpoch)
    ));
    let mut handoff = std::pin::pin!(crate::unlock_handoff::run(
        restart_owner,
        source,
        true,
        false,
        None,
        Some(restore_registration),
        || std::future::ready(crate::api::BridgeUnlockAuthentication {
            unlock: Some(crate::api::BridgeVaultUnlock {
                host: restored.host,
                source: restored.source,
                session_handle: restored.session_handle,
                epoch: restored.epoch,
                editable: true,
                vault_name: restored.vault_name.clone(),
            }),
            recovery: Some(restored.clone()),
        }),
        |_| -> std::future::Ready<Option<crate::api::BridgeEditingAuthorization>> {
            panic!("recovery handoff requested ordinary editing authorization")
        },
        |accepted, recovery| {
            assert_eq!(accepted.writer, Some(restored.writer));
            assert_eq!(recovery.unwrap().registration, restore_registration);
            std::future::ready(true)
        },
        |_| panic!("a committed recovery has no presentation to withdraw"),
        || std::future::ready(true),
        || std::future::ready(true),
    ));
    let mut context = std::task::Context::from_waker(std::task::Waker::noop());
    let std::task::Poll::Ready(result) = std::future::Future::poll(handoff.as_mut(), &mut context)
    else {
        panic!("synthetic handoff callbacks should resolve synchronously");
    };
    assert_eq!(result.unwrap().writer, Some(restored.writer));
    assert!(matches!(
        crate::unlock_handoff::claim_recovery(&restored),
        Err(Error::StaleEpoch)
    ));
    let token = vault_application::SessionToken {
        handle: restored.session_handle,
        epoch: restored.epoch,
    };
    let binding = restored.writer;
    let flow = crate::safe_save_flow::SaveFlow {
        host: &restored_host,
        token,
        binding,
        authority: restored_host.save_status(binding).unwrap().authority,
        ..flow
    };
    let backup_root = selected_backup().unwrap();
    assert_eq!(
        vault_storage::windows_backup::ensure_scoped_snapshot_with_publication(
            &backup_root,
            "0123456789abcdef",
            4,
            1,
            vault_application::backup::BackupKind::Automatic,
            &base.bytes,
            || Ok(()),
            |action| {
                restored_host
                    .save_scope_publication(token, binding, 0, flow.revision, action)
                    .map_err(|_| StorageError::Unavailable)?
            },
        )
        .map(|_| ()),
        Err(StorageError::Unavailable)
    );
    assert!(backup_root.read_dir().unwrap().all(|entry| {
        entry
            .unwrap()
            .path()
            .extension()
            .is_some_and(|extension| extension == "lock")
    }));
    let alternate_source = open(restart_owner, path.to_str().unwrap()).unwrap();
    assert_ne!(alternate_source, source);
    assert!(matches!(
        windows_save_scope::save_recovered_revision(
            &flow,
            restart_owner,
            alternate_source,
            &canonical,
            &*transaction,
            &publication,
            |_| panic!("mismatched source must not reach backup"),
            || panic!("mismatched source must not reach draft replay"),
        ),
        Err(crate::Status::Conflict)
    ));
    assert_eq!(crate::kl_source_revoke(restart_owner, alternate_source), 0);
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    let request = windows_save_scope::request_for_session(restart_owner, token).unwrap();
    let scope = windows_save_scope::registered(&request).unwrap();
    let (mut writer, mut registration) = (0, 0);
    assert_eq!(
        unsafe {
            crate::windows_save_bridge::kl_windows_save_scope_identity(
                restart_owner,
                token.handle,
                token.epoch,
                &mut writer,
                &mut registration,
            )
        },
        0
    );
    assert_eq!(
        (writer, registration),
        (request.writer, request.registration)
    );
    let mut request = request;
    let policy = crate::api::BridgeSafeSavePolicy {
        automatic_enabled: true,
        retention_limit: 4,
    };
    request.registration = 0;
    assert!(matches!(
        scope.with_flow::<()>(&request, &policy, 1, |_| panic!(
            "invalid registration reached save"
        )),
        Err(crate::Status::InvalidHandle)
    ));
    let request = scope.request();
    let offline_backup = directory.path().join("offline-backup");
    std::fs::rename(&backup_root, &offline_backup).unwrap();
    assert!(matches!(
        crate::api::safe_save(
            scope.request(),
            crate::api::BridgeSafeSavePolicy {
                automatic_enabled: true,
                retention_limit: 4,
            },
            1
        ),
        Err(crate::api::BridgeSaveError::BackupFailed)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    assert_eq!(read_draft().unwrap().fingerprint(), fingerprint);
    assert!(!directory.path().join("Backups").exists());
    std::fs::rename(&offline_backup, &backup_root).unwrap();
    // The same formal save now borrows the selected destination through the
    // shared Rust selection lease and shared backup transaction.
    let saved = crate::api::safe_save(
        scope.request(),
        crate::api::BridgeSafeSavePolicy {
            automatic_enabled: policy.automatic_enabled,
            retention_limit: policy.retention_limit,
        },
        1,
    )
    .unwrap();
    assert!(matches!(saved.phase, crate::api::BridgeSavePhase::Clean));
    assert_eq!(saved.saved_revision, 1);
    let mut backups = backup_root
        .read_dir()
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| {
            path.extension()
                .is_some_and(|extension| extension == "kdbx")
        });
    let backup_path = backups.next().unwrap();
    assert!(backups.next().is_none());
    let published = transaction.read_snapshot(name).unwrap();
    assert_eq!(published.bytes, plan.encrypted());
    assert!(restored_host.save_status(binding).unwrap().is_clean_at(1));
    assert!(matches!(
        windows_save_scope::refresh_registered(restart_owner, binding, token.handle, 0, 1),
        Err(crate::Status::StaleEpoch)
    ));
    assert_eq!(
        crate::windows_save_bridge::kl_windows_refresh_saved_location(
            restart_owner,
            binding,
            token.handle,
            token.epoch,
            1
        ),
        0
    );
    let confirmed = crate::api::run_save_state(request.epoch, || {
        let (state, repeated_publication) = scope.save(
            &request,
            &policy,
            1,
            |_, _| panic!("clean retry wrote a backup"),
            || panic!("clean retry replayed the draft"),
        )?;
        assert!(repeated_publication.is_none());
        Ok(state)
    })
    .unwrap();
    assert!(matches!(
        confirmed.phase,
        crate::api::BridgeSavePhase::Clean
    ));
    assert_eq!(confirmed.epoch, token.epoch);
    assert_eq!(confirmed.revision, 1);
    assert_eq!(confirmed.saved_revision, 1);
    let registration = register_recovery_read(source);
    let inspected = crate::api::query_recovery_state(restart_owner, source, registration).unwrap();
    assert!(matches!(
        inspected.disposition,
        crate::api::BridgeRecoveryDisposition::AlreadySaved
    ));
    assert_eq!(
        crate::windows_recovery::kl_recovery_read_scope_unregister(restart_owner, registration),
        0
    );
    let backup_bytes = std::fs::read(&backup_path).unwrap();
    assert_eq!(backup_bytes, base.bytes);
    let backup_host = vault_application::CoreHost::default();
    let backup_token = backup_host
        .unlock(
            &vault_kdbx::EditableKdbxCodec,
            &backup_bytes,
            "fixture-only",
        )
        .unwrap();
    assert_eq!(
        backup_host
            .search(backup_token, ENTRY, 0, 10)
            .unwrap()
            .total,
        1
    );
    assert_eq!(
        backup_host
            .search(backup_token, EDITED, 0, 10)
            .unwrap()
            .total,
        0
    );
    if client.is_some() {
        for (index, (target, title)) in [(&path, EDITED), (&backup_path, ENTRY)]
            .into_iter()
            .enumerate()
        {
            run_client("db-info", target, &[]);
            let exported = directory.path().join(format!("attachment-{index}.bin"));
            run_client(
                "attachment-export",
                target,
                &[title, ATTACHMENT, exported.to_str().unwrap()],
            );
            assert_eq!(std::fs::read(exported).unwrap(), CONTENT);
        }
        run_client("show", &path, &[EDITED]);
        let resaved = directory.path().join("independent-resave.kdbx");
        std::fs::copy(&path, &resaved).unwrap();
        run_client("add", &resaved, &["Synthetic independent entry"]);
        let observed = std::fs::read(resaved).unwrap();
        let reopened = vault_application::CoreHost::default();
        let token = reopened
            .unlock(&vault_kdbx::EditableKdbxCodec, &observed, "fixture-only")
            .unwrap();
        for entry in [EDITED, "Synthetic independent entry"] {
            assert_eq!(reopened.search(token, entry, 0, 10).unwrap().total, 1);
        }
        assert_eq!(reopened.search(token, ENTRY, 0, 10).unwrap().total, 0);
        let edited = reopened.search(token, EDITED, 0, 10).unwrap();
        assert_eq!(
            reopened
                .history_page(token, &edited.entries[0].id, 0, 10)
                .unwrap()
                .total,
            1
        );
        assert_eq!(std::fs::read(&path).unwrap(), published.bytes);
    }
    let entry = restored_host
        .search(token, EDITED, 0, 10)
        .unwrap()
        .entries
        .remove(0);
    let fields = [vault_domain::FieldEdit {
        name: "Title".into(),
        value: "Synthetic second revision".into(),
        protected: None,
        remove: false,
    }];
    let second_plan = restored_host
        .edit_prepare_recoverable(token, binding, &entry.id, &fields, recovery_id, &recovery)
        .unwrap();
    restored_host
        .save_cancel_prepared(second_plan.ticket)
        .unwrap();
    let no_backup = || crate::api::BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: policy.retention_limit,
    };
    let second_save = crate::api::safe_save(scope.request(), no_backup(), 2).unwrap();
    let published = transaction.read_snapshot(name).unwrap();
    assert!(matches!(
        second_save.phase,
        crate::api::BridgeSavePhase::Clean
    ));
    assert_eq!(second_save.saved_revision, 2);
    assert_eq!(published.bytes, second_plan.encrypted());
    if client.is_some() {
        run_client("show", &path, &["Synthetic second revision"]);
    }
    let interrupted_fields = [vault_domain::FieldEdit {
        name: "Title".into(),
        value: "Synthetic confirmed publication".into(),
        protected: None,
        remove: false,
    }];
    let interrupted_plan = restored_host
        .edit_prepare_recoverable(
            token,
            binding,
            &entry.id,
            &interrupted_fields,
            recovery_id,
            &recovery,
        )
        .unwrap();
    restored_host
        .save_cancel_prepared(interrupted_plan.ticket)
        .unwrap();
    let probe = open_transaction(&path, |mutation| {
        windows_save_scope::publish_active_save(mutation, &publication, |_| Ok(()))
    })
    .unwrap();
    let phase = crate::safe_save_flow::commit_recovery(
        &restored_host,
        token,
        binding,
        Some(3),
        published,
        read_draft,
        |ticket, bytes, _| {
            let version = probe.read_snapshot(name)?.version;
            let _active = publication.begin(&restored_host, ticket)?;
            probe
                .commit_with_hook(name, bytes, Some(version), &mut |stage| {
                    if stage == Stage::Published {
                        return Err(std::io::Error::other("synthetic lost publication receipt"));
                    }
                    Ok(())
                })
                .map(|_| unreachable!("injected failure must stop the commit"))
        },
    )
    .unwrap();
    assert_eq!(phase, vault_application::save::SavePhase::Uncertain);
    assert!(open_checked_path(restart_owner, source, &canonical).is_err());
    let registration = windows_save_scope::register_restore(
        restart_owner,
        source,
        canonical.clone(),
        directory.path().to_owned(),
        directory.path().to_owned(),
        publication.clone(),
        transaction.clone(),
    )
    .unwrap();
    let interrupted = restored_host.save_status(binding).unwrap();
    let intent =
        vault_storage::windows_transaction::windows_transaction_artifact(&path, "intent").unwrap();
    let journal = std::fs::read(&intent).unwrap();
    let committed = std::fs::read(&path).unwrap();
    assert_ne!(external, committed);
    std::fs::write(&path, &external).unwrap();
    assert!(matches!(
        windows_save_scope::authorize_editing(
            restart_owner,
            source,
            registration,
            token,
            interrupted.revision,
            Some((binding, interrupted.authority)),
        ),
        Err(crate::Status::Conflict)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), external);
    assert_eq!(std::fs::read(&intent).unwrap(), journal);
    assert_eq!(
        restored_host.save_status(binding).unwrap().attempt,
        interrupted.attempt
    );
    std::fs::write(&path, &committed).unwrap();
    let renewed = windows_save_scope::authorize_editing(
        restart_owner,
        source,
        registration,
        token,
        interrupted.revision,
        Some((binding, interrupted.authority)),
    )
    .unwrap();
    assert_eq!(renewed.saved_revision, 3);
    assert!(!intent.exists());
    assert_eq!(renewed.revision, 3);
    let published =
        observe_selected_transaction(restart_owner, source, &canonical, transaction.as_ref())
            .unwrap();
    assert_eq!(published.bytes, interrupted_plan.encrypted());
    if client.is_some() {
        run_client("show", &path, &["Synthetic confirmed publication"]);
    }
    for claim in [false, true] {
        windows_save_scope::confirm_editing(
            restart_owner,
            source,
            registration,
            token,
            renewed.writer,
            renewed.authority,
            claim,
        )
        .unwrap();
    }
    let renewed_request = windows_save_scope::request_for_session(restart_owner, token).unwrap();
    let next_plan = restored_host
        .edit_prepare_recoverable(token, binding, &entry.id, &fields, recovery_id, &recovery)
        .unwrap();
    restored_host
        .save_cancel_prepared(next_plan.ticket)
        .unwrap();
    let saved_again = crate::api::safe_save(renewed_request, no_backup(), 4).unwrap();
    assert_eq!(saved_again.saved_revision, 4);
    assert_eq!(
        crate::windows_save_bridge::kl_windows_refresh_saved_location(
            restart_owner,
            binding,
            token.handle,
            token.epoch,
            4,
        ),
        0,
    );
    let published =
        observe_selected_transaction(restart_owner, source, &canonical, transaction.as_ref())
            .unwrap();
    assert_eq!(published.bytes, next_plan.encrypted());
    if client.is_some() {
        run_client("show", &path, &["Synthetic second revision"]);
    }
    crate::api::abandon_vault_unlock(restart_owner, token.handle, token.epoch).unwrap();
    assert!(matches!(
        windows_save_scope::registered(&request),
        Err(crate::Status::InvalidHandle)
    ));
    assert_eq!(std::fs::read(&path).unwrap(), published.bytes);
    crate::api::lock_vault_sessions(restart_owner).unwrap();
    assert!(matches!(
        windows_save_scope::registered(&request),
        Err(crate::Status::InvalidHandle)
    ));
    crate::api::close_document_host(restart_owner).unwrap();
    assert!(matches!(
        windows_save_scope::registered(&request),
        Err(crate::Status::InvalidHandle)
    ));
    assert!(matches!(
        scope.with_flow::<()>(&request, &policy, 1, |_| panic!("closed host reached save")),
        Err(crate::Status::InvalidHandle)
    ));
    let owner = crate::api::create_document_host().unwrap();
    let source = open(owner, path.to_str().unwrap()).unwrap();
    let mut cleanup = 0;
    let status = unsafe {
        crate::windows_recovery::kl_windows_recovery_cleanup_scope_register(
            owner,
            source,
            root.as_ptr(),
            root.len(),
            original_path.as_ptr(),
            original_path.len(),
            &mut cleanup,
        )
    };
    assert_eq!(status, 0);
    crate::api::cleanup_saved_recovery(owner, source, cleanup).unwrap();
    assert!(!directory.path().join(recovery_id.file_name()).exists());
    assert_eq!(std::fs::read(&path).unwrap(), published.bytes);
    crate::api::close_document_host(owner).unwrap();

    // A restart can see the published file with only the transaction journal left.
    let probe = open_transaction(&path, publish_transaction_probe).unwrap();
    let version = probe.read_snapshot(name).unwrap().version;
    assert!(matches!(
        probe.commit_with_hook(
            name,
            interrupted_plan.encrypted(),
            Some(version),
            &mut |stage| {
                if stage == Stage::Published {
                    return Err(std::io::Error::other("synthetic crash after publication"));
                }
                Ok(())
            }
        ),
        Err(StorageError::CommitUncertain)
    ));
    assert!(intent.exists());
    let owner = crate::api::create_document_host().unwrap();
    let source = open(owner, path.to_str().unwrap()).unwrap();
    let host = crate::hosts().get(owner).unwrap();
    let token = host
        .unlock_source(
            &vault_kdbx::EditableKdbxCodec,
            source,
            vault_application::UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        )
        .unwrap();
    assert!(intent.exists());
    #[cfg(feature = "windows-local-write")]
    {
        let registration = windows_save_scope::register_restore(
            owner,
            source,
            canonical.clone(),
            directory.path().to_owned(),
            directory.path().to_owned(),
            publication.clone(),
            transaction.clone(),
        )
        .unwrap();
        let unclaimed =
            windows_save_scope::authorize_editing(owner, source, registration, token, 0, None)
                .unwrap();
        windows_save_scope::close_restore_registration(owner, registration).unwrap();
        assert!(matches!(
            host.save_status(unclaimed.writer),
            Err(vault_domain::CoreError::InvalidHandle)
        ));
        assert_eq!(host.session_revision(token).unwrap(), 0);
        assert_eq!(std::fs::read(&path).unwrap(), interrupted_plan.encrypted());
    }
    let registration = windows_save_scope::register_restore(
        owner,
        source,
        canonical.clone(),
        directory.path().to_owned(),
        directory.path().to_owned(),
        publication.clone(),
        transaction.clone(),
    )
    .unwrap();
    let authorization =
        windows_save_scope::authorize_editing(owner, source, registration, token, 0, None).unwrap();
    for claim in [false, true] {
        windows_save_scope::confirm_editing(
            owner,
            source,
            registration,
            token,
            authorization.writer,
            authorization.authority,
            claim,
        )
        .unwrap();
    }
    assert!(!intent.exists());
    assert_eq!(std::fs::read(&path).unwrap(), interrupted_plan.encrypted());
    crate::api::close_document_host(owner).unwrap();
}

#[cfg(all(windows, any(test, feature = "windows-local-write")))]
pub(super) fn clear_save_registrations(owner: u64) {
    windows_save_scope::clear(owner, None);
}

#[cfg(windows)]
pub(crate) fn clear_paths(owner: u64) {
    #[cfg(any(test, feature = "windows-local-write"))]
    windows_save_scope::clear(owner, None);
    SELECTED_PATHS
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .retain(|(host, _), _| *host != owner);
}

#[cfg(windows)]
pub(crate) fn clear_source_path(owner: u64, source: u64) {
    #[cfg(any(test, feature = "windows-local-write"))]
    windows_save_scope::clear(owner, Some(source));
    SELECTED_PATHS
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .remove(&(owner, source));
}

/// Stable locator for the exact adopted Windows document. Derive it from
/// its final path because a qualified atomic save replaces the NTFS file ID.
#[cfg(all(windows, feature = "windows-local-write"))]
pub(crate) fn windows_quick_identity(
    owner: u64,
    source: u64,
    selection: &str,
) -> Result<vault_application::quick_unlock::EnrollmentSourceIdentity, crate::Status> {
    use sha2::{Digest, Sha256};
    use std::os::windows::ffi::OsStrExt;
    let file = open_regular_document(selection).map_err(|_| crate::Status::NotFound)?;
    let path = opened_document_path(&file).map_err(|_| crate::Status::Conflict)?;
    check_open_file(owner, source, &path, &file)?;
    let mut hash = Sha256::new();
    hash.update(b"Keelune Windows Hello location v1");
    for unit in path.as_os_str().encode_wide() {
        hash.update(unit.to_le_bytes());
    }
    Ok(vault_application::quick_unlock::EnrollmentSourceIdentity::new(hash.finalize().into())?)
}

/// Probe OS permissions without creating or changing any file. A readable
/// source remains readable when its file or parent lacks write access.
#[cfg(all(windows, feature = "windows-local-write"))]
pub(crate) fn windows_source_can_write(owner: u64, source: u64) -> bool {
    let Ok(paths) = SELECTED_PATHS.lock() else {
        return false;
    };
    let path = paths
        .get(&(owner, source))
        .map(|selected| selected.path.clone());
    drop(paths);
    let Some(path) = path else {
        // Synthetic typed-unlock tests also use in-memory document sources.
        return cfg!(test);
    };
    // Compare the stamp through the same read access used to bind the source.
    // The writable handle is only a permission probe.
    open_checked_path(owner, source, &path).is_ok() && windows_path_can_write(&path)
}

/// A display hint only. Actual authorization still binds the selected file
/// identity and the live session in windows_source_can_write.
#[cfg(all(windows, feature = "windows-local-write"))]
pub(crate) fn windows_path_can_write(path: &std::path::Path) -> bool {
    windows_writable_handle(path).is_some() && windows_writer_directory_available(path)
}

#[cfg(all(windows, feature = "windows-local-write"))]
fn windows_writer_directory_available(path: &std::path::Path) -> bool {
    let publication = std::sync::Arc::new(windows_save_scope::ActivePublication::default());
    windows_save_scope::open_save_transaction(path, &publication).is_ok()
}

#[cfg(all(windows, feature = "windows-local-write"))]
fn windows_writable_handle(path: &std::path::Path) -> Option<std::fs::File> {
    use std::os::windows::fs::{MetadataExt, OpenOptionsExt};
    const FILE_ATTRIBUTE_READONLY: u32 = 0x1;
    const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
    const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
    const GENERIC_WRITE: u32 = 0x4000_0000;
    const DELETE: u32 = 0x0001_0000;
    let file = std::fs::OpenOptions::new()
        .access_mode(GENERIC_WRITE | DELETE)
        .share_mode(7)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(path)
        .ok()?;
    if !file.metadata().is_ok_and(|info| {
        info.is_file()
            && info.file_attributes() & (FILE_ATTRIBUTE_READONLY | FILE_ATTRIBUTE_REPARSE_POINT)
                == 0
    }) {
        return None;
    }
    Some(file)
}

#[cfg(windows)]
pub(crate) fn open_checked_path(
    owner: u64,
    source: u64,
    path: &std::path::Path,
) -> Result<std::fs::File, crate::Status> {
    let file = open_regular_document(path.to_str().ok_or(crate::Status::Conflict)?)
        .map_err(|_| crate::Status::Conflict)?;
    check_open_file(owner, source, path, &file)?;
    Ok(file)
}

#[cfg(windows)]
pub(crate) fn check_open_file(
    owner: u64,
    source: u64,
    path: &std::path::Path,
    file: &std::fs::File,
) -> Result<(), crate::Status> {
    let opened = opened_document_path(file).map_err(|_| crate::Status::Conflict)?;
    if opened != path {
        return Err(crate::Status::Conflict);
    }
    let stamp = document_stamp(file).ok_or(crate::Status::Conflict)?;
    let selected = SELECTED_PATHS.lock().map_err(|_| crate::Status::Internal)?;
    if selected
        .get(&(owner, source))
        .is_some_and(|stored| stored.path == path && stored.stamp.as_ref() == Some(&stamp))
    {
        Ok(())
    } else {
        Err(crate::Status::Conflict)
    }
}

#[cfg(any(unix, windows))]
pub(super) fn open_regular_document(path: &str) -> Result<std::fs::File, Error> {
    let mut options = std::fs::OpenOptions::new();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        // A FIFO can block open before the regular-file check.
        options.custom_flags(libc::O_NONBLOCK);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        use std::path::{Component, Path, Prefix};
        const FILE_SHARE_READ: u32 = 1;
        const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
        let mut components = Path::new(path).components();
        if !matches!(
            components.next(),
            Some(Component::Prefix(prefix))
                if matches!(prefix.kind(), Prefix::Disk(_) | Prefix::VerbatimDisk(_)
                    | Prefix::UNC(..) | Prefix::VerbatimUNC(..))
        ) || components.next() != Some(Component::RootDir)
            || components.any(|part| {
                matches!(part, Component::Normal(name)
                if !vault_storage::is_windows_file_component(name))
            })
        {
            return Err(Error::InvalidDatabase);
        }
        // Keep the snapshot handle open without granting write or delete sharing.
        options.share_mode(FILE_SHARE_READ);
        options.custom_flags(FILE_FLAG_OPEN_REPARSE_POINT);
    }
    let file = options.open(path).map_err(|error| {
        #[cfg(windows)]
        match error.kind() {
            std::io::ErrorKind::NotFound => Error::NotFound,
            std::io::ErrorKind::PermissionDenied => Error::PermissionDenied,
            _ => Error::StorageUnavailable,
        }
        #[cfg(unix)]
        {
            let _ = error;
            Error::NotFound
        }
    })?;
    let metadata = file.metadata().map_err(|_| Error::NotFound)?;
    if !metadata.is_file() {
        return Err(Error::InvalidDatabase);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        if metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(file)
}

#[cfg(unix)]
pub(crate) fn same_document(before: &std::fs::Metadata, after: &std::fs::Metadata) -> bool {
    use std::os::unix::fs::MetadataExt;

    after.is_file()
        && before.dev() == after.dev()
        && before.ino() == after.ino()
        && before.len() == after.len()
        && before.mtime() == after.mtime()
        && before.mtime_nsec() == after.mtime_nsec()
        && before.ctime() == after.ctime()
        && before.ctime_nsec() == after.ctime_nsec()
}

#[cfg(windows)]
fn opened_document_path(file: &std::fs::File) -> Result<std::path::PathBuf, Error> {
    use std::os::windows::{ffi::OsStringExt, io::AsRawHandle};

    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetFinalPathNameByHandleW(
            file: std::os::windows::io::RawHandle,
            path: *mut u16,
            capacity: u32,
            flags: u32,
        ) -> u32;
    }

    // Resolve the handle being read even if an ancestor of the input path moves.
    let handle = file.as_raw_handle();
    let capacity = unsafe { GetFinalPathNameByHandleW(handle, std::ptr::null_mut(), 0, 0) };
    if capacity == 0 || capacity > 32_768 {
        return Err(Error::Conflict);
    }
    let mut path = vec![0; capacity as usize];
    let length = unsafe { GetFinalPathNameByHandleW(handle, path.as_mut_ptr(), capacity, 0) };
    if length == 0 || length >= capacity {
        return Err(Error::Conflict);
    }
    Ok(std::ffi::OsString::from_wide(&path[..length as usize]).into())
}

#[cfg(any(unix, windows))]
pub fn open(owner: u64, path: &str) -> Result<u64, Error> {
    let host = crate::hosts().get(owner).map_err(Error::from)?;
    let source = host.source_create().map_err(Error::from)?;
    let result = (|| {
        let (_, _resources) = super::source_snapshot::refresh(&host, source, |_ticket| {
            let opened = open_regular_document(path);
            #[cfg(all(windows, any(test, feature = "windows-local-write")))]
            let opened = match opened {
                Err(Error::NotFound) => reopen_windows_document(path, &host, _ticket),
                result => result,
            };
            let mut file = opened?;
            #[cfg(windows)]
            let selected = SelectedDocument {
                path: opened_document_path(&file)?,
                stamp: document_stamp(&file),
            };
            let before = file.metadata().map_err(|_| Error::NotFound)?;
            let maximum = vault_application::storage::MAX_SNAPSHOT_BYTES;
            if before.len() > maximum as u64 {
                return Err(Error::ResourceLimit);
            }
            let mut bytes = Vec::new();
            file.by_ref()
                .take(maximum as u64 + 1)
                .read_to_end(&mut bytes)
                .map_err(|_| Error::Internal)?;
            if bytes.len() > maximum {
                return Err(Error::ResourceLimit);
            }
            let after = file.metadata().map_err(|_| Error::Conflict)?;
            if bytes.len() as u64 != before.len() || before.len() != after.len() {
                return Err(Error::Conflict);
            }
            #[cfg(windows)]
            if selected.stamp.is_some() && selected.stamp != document_stamp(&file) {
                return Err(Error::Conflict);
            }
            #[cfg(unix)]
            {
                let selected = std::fs::metadata(path).map_err(|_| Error::Conflict)?;
                if !same_document(&before, &after) || !same_document(&after, &selected) {
                    return Err(Error::Conflict);
                }
            }
            #[cfg(windows)]
            let resources = (file, selected);
            #[cfg(not(windows))]
            let resources = file;
            Ok::<_, Error>((bytes, resources))
        })?;
        #[cfg(windows)]
        {
            let mut paths = SELECTED_PATHS.lock().map_err(|_| Error::Internal)?;
            let current = crate::hosts().get(owner).map_err(Error::from)?;
            if !std::sync::Arc::ptr_eq(&host, &current) {
                return Err(Error::Conflict);
            }
            let state = host.host_snapshot().map_err(Error::from)?;
            paths.retain(|(key_owner, key_source), _| {
                *key_owner != owner
                    || state
                        .sources
                        .iter()
                        .any(|entry| entry.handle == *key_source)
            });
            paths.insert((owner, source), _resources.1);
        }
        Ok(source)
    })();
    if result.is_err() {
        let _ = host.source_revoke(source);
    }
    result
}

#[cfg(all(windows, any(test, feature = "windows-local-write")))]
fn reopen_windows_document(
    path: &str,
    host: &vault_application::CoreHost,
    ticket: vault_application::source::SourceReadTicket,
) -> Result<std::fs::File, Error> {
    use std::sync::atomic::{AtomicBool, Ordering};
    use vault_application::storage::StorageError;
    let revoked = AtomicBool::new(false);
    let result = vault_storage::windows_transaction::restore_displaced_name_with(
        std::path::Path::new(path),
        windows_publication::transaction_file_stamp,
        |mutation| {
            host.publish_source_repair(ticket, || mutation.execute())
                .unwrap_or_else(|_| {
                    revoked.store(true, Ordering::Relaxed);
                    Err(std::io::ErrorKind::PermissionDenied.into())
                })
        },
    );
    if revoked.load(Ordering::Relaxed) {
        return Err(Error::StaleEpoch);
    }
    match result {
        Ok(()) | Err(StorageError::NotFound | StorageError::InvalidLocator) => {
            open_regular_document(path)
        }
        Err(StorageError::ReadOnly) => Err(Error::PermissionDenied),
        Err(StorageError::Conflict) => Err(Error::Conflict),
        Err(StorageError::RecoveryRequired) => Err(Error::RecoveryRequired),
        Err(StorageError::CommitUncertain) => Err(Error::CommitUncertain),
        Err(StorageError::ResourceLimit) => Err(Error::ResourceLimit),
        Err(_) => Err(Error::StorageUnavailable),
    }
}

#[cfg(not(any(unix, windows)))]
pub fn open(_owner: u64, _path: &str) -> Result<u64, Error> {
    // TODO: Require a stable file identity and modification witness on this host.
    Err(Error::Internal)
}

#[cfg(all(test, windows))]
#[test]
fn windows_snapshot_handle_blocks_writes_until_released() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("snapshot.kdbx");
    std::fs::write(&path, b"synthetic snapshot").unwrap();
    let transaction = open_transaction(&path, publish_transaction_probe).unwrap();
    let base = transaction.read_snapshot("snapshot.kdbx").unwrap();

    let handle = open_regular_document(path.to_str().unwrap()).unwrap();
    assert!(std::fs::OpenOptions::new().write(true).open(&path).is_err());
    assert!(std::fs::remove_file(&path).is_err());
    assert!(
        transaction
            .commit("snapshot.kdbx", b"replacement", Some(base.version))
            .is_err()
    );
    assert_eq!(std::fs::read(&path).unwrap(), base.bytes);
    drop(handle);

    transaction.recover("snapshot.kdbx").unwrap();
    let base = transaction.read_snapshot("snapshot.kdbx").unwrap();
    transaction
        .commit("snapshot.kdbx", b"replacement", Some(base.version))
        .unwrap();
    std::fs::remove_file(&path).unwrap();
}

#[cfg(all(test, windows))]
#[test]
fn windows_document_reader_rejects_alternate_streams_and_device_namespaces() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("synthetic.kdbx");
    std::fs::write(&path, b"synthetic snapshot").unwrap();
    let path = path.to_str().unwrap();
    assert!(open_regular_document(path).is_ok());
    assert!(matches!(
        open_regular_document(&format!("{path}:$DATA")),
        Err(Error::InvalidDatabase)
    ));
    assert!(matches!(
        open_regular_document(r"\\.\pipe\keelune-synthetic"),
        Err(Error::InvalidDatabase)
    ));
    for name in ["NUL.kdbx", "COM1.kdbx", "LPT².kdbx"] {
        let path = directory.path().join(name);
        assert!(matches!(
            open_regular_document(path.to_str().unwrap()),
            Err(Error::InvalidDatabase)
        ));
    }
}

#[cfg(all(test, any(windows, all(unix, feature = "local-product"))))]
mod tests {
    use super::*;
    use crate::api::{BridgeUnlockError, lock_vault_sessions};
    use crate::typed_unlock::attempts::unlock_and_claim;
    #[cfg(windows)]
    #[test]
    fn windows_created_vault_can_be_opened_and_claimed() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("created.kdbx");
        let owner = crate::api::create_document_host().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let authority = crate::creation_receipt::CreationAuthority::new(
            host.clone(),
            std::sync::Arc::new(host.new_vault_ticket().unwrap()),
        );
        authority
            .prepare(
                &vault_kdbx::NewKdbxVault,
                "Synthetic",
                "fixture-only",
                || Ok(()),
            )
            .unwrap();
        let store = vault_storage::windows_creation::WindowsNewVaultFile { destination: &path };
        let mut prepared = authority.plan.lock().unwrap();
        let plan = prepared.as_mut().unwrap();
        plan.execute(&authority.host, &store, false).unwrap();
        let receipt = crate::creation_receipt::receipt(owner, 1, 2, plan);
        use crate::creation_receipt::{creation_error, error};
        use vault_application::{creation::CreationError, storage::StorageError};
        assert!(matches!(
            error(creation_error(CreationError::Storage(
                StorageError::CommitUncertain
            ))),
            crate::api::BridgeVaultCreationError::CommitUncertain
        ));
        assert!(matches!(
            receipt.phase,
            crate::api::BridgeVaultCreationPhase::Created
        ));
        let source =
            crate::api::open_document_source(owner, path.to_str().unwrap().into()).unwrap();
        let unlocked = unlock_and_claim(owner, source, "fixture-only", false).unwrap();
        assert!(!unlocked.editable);
        assert_eq!(unlocked.vault_name.as_deref(), Some("Synthetic"));
        let other_directory = tempfile::tempdir().unwrap();
        let copy = other_directory.path().join(path.file_name().unwrap());
        std::fs::copy(&path, &copy).unwrap();
        let other_transaction = open_transaction(&copy, publish_transaction_probe).unwrap();
        assert!(matches!(
            observe_selected_transaction(
                owner,
                source,
                &path.canonicalize().unwrap(),
                &*other_transaction
            ),
            Err(StorageError::Conflict)
        ));
        let root = directory.path().to_str().unwrap().as_bytes();
        let selected = path.to_str().unwrap().as_bytes();
        let mut registration = 0;
        let status = unsafe {
            crate::windows_recovery::kl_windows_recovery_read_scope_register(
                owner,
                source,
                root.as_ptr(),
                root.len(),
                selected.as_ptr(),
                selected.len(),
                &mut registration,
            )
        };
        assert_eq!(status, 0);
        assert_eq!(crate::kl_source_revoke(owner, source), 0);
        assert!(matches!(
            open_checked_path(owner, source, &path.canonicalize().unwrap()),
            Err(crate::Status::Conflict)
        ));
        assert_eq!(
            crate::windows_recovery::kl_recovery_read_scope_unregister(owner, registration),
            crate::Status::InvalidHandle as u32
        );
        crate::api::close_document_host(owner).unwrap();
    }

    #[cfg(windows)]
    #[test]
    fn windows_recovery_rejects_a_handle_from_an_alternate_hard_link() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let directory = tempfile::tempdir().unwrap();
        let alternate_directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("selected.kdbx");
        let alias = alternate_directory.path().join("selected.kdbx");
        let mut database = keepass::db::Database::new();
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        database
            .save(
                &mut std::fs::File::create(&path).unwrap(),
                keepass::DatabaseKey::new().with_password("fixture-only"),
            )
            .unwrap();
        std::fs::hard_link(&path, &alias).unwrap();
        let owner = crate::api::create_document_host().unwrap();
        let source = open(owner, path.to_str().unwrap()).unwrap();
        let canonical = path.canonicalize().unwrap();
        let selected = open_checked_path(owner, source, &canonical).unwrap();
        let alternate = open_regular_document(alias.to_str().unwrap()).unwrap();
        assert!(document_stamp(&selected).unwrap() == document_stamp(&alternate).unwrap());
        assert!(matches!(
            check_open_file(owner, source, &canonical, &alternate),
            Err(crate::Status::Conflict)
        ));
        let transaction = open_transaction(&alias, publish_transaction_probe).unwrap();
        assert!(matches!(
            observe_selected_transaction(owner, source, &canonical, &*transaction),
            Err(vault_application::storage::StorageError::Conflict)
        ));
        crate::api::close_document_host(owner).unwrap();
    }
    #[test]
    fn document_unlock_validates_credentials_and_revocation() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let owner = crate::hosts().create().unwrap();
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let path = dir.path().join("vault.kdbx");
        db.save(
            &mut std::fs::File::create(&path).unwrap(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let source = open(owner, path.to_str().unwrap()).unwrap();
        #[cfg(windows)]
        {
            use crate::windows_recovery::{
                kl_recovery_read_scope_unregister, kl_windows_recovery_read_scope_register,
            };
            let directory = dir.path().to_str().unwrap().as_bytes();
            let selected = path.to_str().unwrap().as_bytes();
            let mut registration = 0;
            let alternate = dir.path().join("other.kdbx");
            std::fs::copy(&path, &alternate).unwrap();
            let alternate = alternate.to_str().unwrap().as_bytes();
            assert_eq!(
                unsafe {
                    kl_windows_recovery_read_scope_register(
                        owner,
                        source,
                        directory.as_ptr(),
                        directory.len(),
                        alternate.as_ptr(),
                        alternate.len(),
                        &mut registration,
                    )
                },
                crate::Status::Conflict as u32,
            );
            let status = unsafe {
                kl_windows_recovery_read_scope_register(
                    owner,
                    source,
                    directory.as_ptr(),
                    directory.len(),
                    selected.as_ptr(),
                    selected.len(),
                    &mut registration,
                )
            };
            assert_eq!(status, 0);
            let recovery = crate::api::query_recovery_state(owner, source, registration).unwrap();
            assert!(matches!(
                recovery.disposition,
                crate::api::BridgeRecoveryDisposition::None
            ));
            use sha2::{Digest, Sha256};
            let canonical = path.canonicalize().unwrap();
            let id: String = Sha256::digest(canonical.as_os_str().as_encoded_bytes())
                .iter()
                .map(|byte| format!("{byte:02x}"))
                .collect();
            let damaged = dir.path().join(format!("recovery-{id}.klr"));
            std::fs::write(&damaged, b"damaged synthetic recovery envelope").unwrap();
            assert!(matches!(
                crate::api::query_recovery_state(owner, source, registration),
                Err(crate::api::BridgeRecoveryStateError::RecoveryRequired)
            ));
            std::fs::remove_file(damaged).unwrap();
            let original = std::fs::read(&path).unwrap();
            let modified = std::fs::metadata(&path).unwrap().modified().unwrap();
            std::thread::sleep(std::time::Duration::from_millis(25));
            std::fs::write(&path, &original).unwrap();
            std::fs::OpenOptions::new()
                .write(true)
                .open(&path)
                .unwrap()
                .set_times(std::fs::FileTimes::new().set_modified(modified))
                .unwrap();
            assert!(matches!(
                crate::api::query_recovery_state(owner, source, registration),
                Err(crate::api::BridgeRecoveryStateError::Conflict)
            ));
            let moved = dir.path().join("previous.kdbx");
            std::fs::rename(&path, &moved).unwrap();
            std::fs::copy(&moved, &path).unwrap();
            assert!(matches!(
                open_checked_path(owner, source, &canonical),
                Err(crate::Status::Conflict)
            ));
            assert!(matches!(
                crate::api::query_recovery_state(owner, source, registration),
                Err(crate::api::BridgeRecoveryStateError::Conflict)
            ));
            lock_vault_sessions(owner).unwrap();
            assert!(matches!(
                crate::api::query_recovery_state(owner, source, registration),
                Err(crate::api::BridgeRecoveryStateError::InvalidHandle)
            ));
            assert_eq!(kl_recovery_read_scope_unregister(owner, registration), 2);
            assert!(crate::api::query_recovery_state(owner, source, registration).is_err());
        }
        assert!(matches!(
            unlock_and_claim(owner, source, "wrong-synthetic", false),
            Err(BridgeUnlockError::AuthenticationFailed)
        ));
        let token = unlock_and_claim(owner, source, "fixture-only", false).unwrap();
        assert!(!token.editable);
        #[cfg(windows)]
        {
            use crate::api::BridgeEditingAuthorizationError;
            #[cfg(feature = "windows-write-acceptance")]
            let expected = BridgeEditingAuthorizationError::InvalidHandle;
            #[cfg(not(feature = "windows-write-acceptance"))]
            let expected = BridgeEditingAuthorizationError::StorageUnavailable;
            let result = crate::api::authorize_vault_editing(
                owner,
                source,
                0,
                token.session_handle,
                token.epoch,
                0,
                None,
                None,
            );
            assert_eq!(result.err(), Some(expected));
        }
        lock_vault_sessions(owner).unwrap();
        let host = crate::hosts().get(owner).unwrap();
        assert!(host.host_snapshot().unwrap().sessions.is_empty());
        let reopened = unlock_and_claim(owner, source, "fixture-only", false).unwrap();
        assert_ne!(
            (token.session_handle, token.epoch),
            (reopened.session_handle, reopened.epoch)
        );
        assert_eq!(crate::kl_host_destroy(owner), 0);
        assert!(unlock_and_claim(owner, source, "fixture-only", false).is_err());
    }
    #[test]
    fn workspace_queries_use_the_group_or_persisted_favorites_before_sorting() {
        use crate::api::{
            BridgeEntryOrder, BridgeEntryQuery, BridgeEntryQueryKind, BridgeWorkspaceEntryOptions,
            BridgeMetadataScope, query_entry_page, query_favorite_entry_page, workspace_favorites,
        };

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let directory = tempfile::tempdir().unwrap();
        let owner = crate::hosts().create().unwrap();
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut root = db.root_mut();
        root.add_entry()
            .set_unprotected("Title", "needle elsewhere");
        let mut group = root.add_group();
        group.name = "Synthetic".into();
        let group_id = group.id().uuid().to_string();
        let mut favorite = group.add_entry();
        favorite.set_unprotected("Title", "张 needle");
        let favorite_id = favorite.id().uuid().to_string();
        group.add_entry().set_unprotected("Title", "Alice needle");
        group.add_entry().set_unprotected("Title", "Bob");
        let mut bin = root.add_group();
        let bin_id = bin.id().uuid();
        let mut recycled = bin.add_entry();
        recycled.set_unprotected("Title", "Recycled needle");
        let recycled_id = recycled.id().uuid().to_string();
        db.meta.recyclebin_uuid = Some(bin_id);
        db.meta.recyclebin_enabled = Some(true);
        let path = directory.path().join("workspace.kdbx");
        db.save(
            &mut std::fs::File::create(&path).unwrap(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let source = open(owner, path.to_str().unwrap()).unwrap();
        let session = unlock_and_claim(owner, source, "fixture-only", false).unwrap();
        let matches = query_entry_page(
            owner,
            session.session_handle,
            session.epoch,
            0,
            BridgeEntryQuery {
                kind: BridgeEntryQueryKind::All,
                value: String::new(),
                workspace: Some(BridgeWorkspaceEntryOptions {
                    search: "needle".into(),
                    group: Some(group_id),
                    tag: None,
                    order: BridgeEntryOrder::Title,
                    descending: false,
                }),
            },
        )
        .unwrap();
        assert_eq!(matches.total, 2);
        assert_eq!(matches.entries[0].title.as_deref(), Some("Alice needle"));
        assert_eq!(matches.entries[1].title_group.as_deref(), Some("Z"));
        let metadata_directory = directory.path().to_str().unwrap().to_owned();
        let scope = BridgeMetadataScope {
            host: owner,
            session: session.session_handle,
            epoch: session.epoch,
        };
        for id in [&favorite_id, &recycled_id] {
            futures::executor::block_on(workspace_favorites(
                metadata_directory.clone(),
                scope.clone(),
                || Box::pin(async { Some("null".into()) }),
                Some(id.clone()),
            ))
            .unwrap();
        }
        let favorites = |search: &str, offset| {
            futures::executor::block_on(query_favorite_entry_page(
                metadata_directory.clone(),
                scope.clone(),
                || panic!("an existing Rust record must supersede the legacy provider"),
                offset,
                search.into(),
                BridgeEntryOrder::Title,
                false,
            ))
        };
        let matching = favorites("needle", 100).unwrap();
        assert_eq!(matching.total, 1);
        assert_eq!(matching.offset, 0);
        assert_eq!(matching.entries[0].id, favorite_id);
        assert_eq!(favorites("elsewhere", 0).unwrap().total, 0);
        futures::executor::block_on(workspace_favorites(
            metadata_directory.clone(),
            scope.clone(),
            || panic!("legacy migration already completed"),
            Some(favorite_id),
        ))
        .unwrap();
        assert_eq!(favorites("needle", 0).unwrap().total, 0);
        lock_vault_sessions(owner).unwrap();
        assert!(favorites("", 0).is_err());
        assert_eq!(crate::kl_host_destroy(owner), 0);
    }

    #[test]
    fn invalid_document_does_not_create_a_source() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("not-a-vault");
        std::fs::write(&path, b"not a database").unwrap();
        let owner = crate::hosts().create().unwrap();
        assert!(matches!(
            open(owner, path.to_str().unwrap()),
            Err(Error::InvalidDatabase)
        ));
        crate::kl_host_destroy(owner);
        assert!(open(owner, path.to_str().unwrap()).is_err());
    }
}
