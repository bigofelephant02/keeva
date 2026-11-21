//! Real KDBX -> typed forward/save/inverse/save/redo/save acceptance artifacts.
//! Compiled only into Rust tests. Never an application fixture or debug endpoint.
use super::*;
use crate::api::*;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeSet,
    fs::{self, File},
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
    path::{Path, PathBuf},
};
use vault_application::save::CommitOutcome;

const PASSWORD: &str = "fixture-only";
const MARKER: &str = "KEEPLUNE_SYNTHETIC_STRUCTURAL_UNDO_V1\n";
#[derive(Clone, Serialize, Deserialize)]
struct Targets {
    entry_primary: String,
    entry_secondary: String,
    entry_recycled: String,
    group_source: String,
    group_destination: String,
    group_subject: String,
    group_recycled: String,
    #[serde(default)]
    entry_sentinel: Option<String>,
}
fn seed() -> (Vec<u8>, Targets) {
    use keepass::{
        DatabaseKey,
        db::{Database, Value},
    };
    let mut db = Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    db.meta.history_max_items = Some(-1);
    db.meta.history_max_size = Some(-1);
    let root = db.root().id();
    let source = db.group_mut(root).unwrap().add_group().id();
    let destination = db.group_mut(root).unwrap().add_group().id();
    let subject = db.group_mut(source).unwrap().add_group().id();
    let bin = db.group_mut(root).unwrap().add_group().id();
    let recycled_group = db.group_mut(source).unwrap().add_group().id();
    db.group_mut(recycled_group).unwrap().move_to(bin).unwrap();
    db.meta.recyclebin_uuid = Some(bin.uuid());
    db.meta.recyclebin_enabled = Some(true);
    for (id, label) in [
        (source, "Source"),
        (destination, "Destination"),
        (subject, "Subject"),
        (bin, "Recycle"),
        (recycled_group, "Recycled group"),
    ] {
        db.group_mut(id).unwrap().name = label.into();
    }
    let mut entries = Vec::new();
    for label in ["primary", "secondary", "recycled", "untouched sentinel"] {
        let mut group = db.group_mut(source).unwrap();
        let mut entry = group.add_entry();
        entry.set_unprotected("Title", format!("synthetic {label}"));
        entry.set_protected("Password", "synthetic structural payload");
        entry.tags = vec!["shared".into(), "keep".into()];
        entry.add_attachment("synthetic.bin", Value::Unprotected(vec![0, 13, 255]));
        let previous = (*entry).clone();
        entry.history.get_or_insert_default().append_entry(previous);
        entries.push(entry.id());
    }
    db.entry_mut(entries[2]).unwrap().move_to(bin).unwrap();
    let targets = Targets {
        entry_primary: entries[0].uuid().to_string(),
        entry_secondary: entries[1].uuid().to_string(),
        entry_recycled: entries[2].uuid().to_string(),
        group_source: source.uuid().to_string(),
        group_destination: destination.uuid().to_string(),
        group_subject: subject.uuid().to_string(),
        group_recycled: recycled_group.uuid().to_string(),
        entry_sentinel: Some(entries[3].uuid().to_string()),
    };
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    (bytes, targets)
}
fn external_seed() -> Option<(Vec<u8>, Targets, PathBuf)> {
    let directory = std::env::var_os("KEEPLUNE_SYNTHETIC_UNDO_DIR")?;
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .unwrap();
    let allowed = root.join("target/structural-undo-interop");
    assert!(
        !fs::symlink_metadata(&allowed)
            .unwrap()
            .file_type()
            .is_symlink(),
        "synthetic workspace may not be a symlink"
    );
    let directory = PathBuf::from(directory).canonicalize().unwrap();
    assert!(
        directory == allowed.canonicalize().unwrap(),
        "synthetic exporter directory is not the marked repository workspace"
    );
    assert!(
        fs::read(directory.join(".marker")).unwrap() == MARKER.as_bytes(),
        "synthetic marker mismatch"
    );
    for name in [".marker", "input.kdbx", "targets.json"] {
        assert!(
            !fs::symlink_metadata(directory.join(name))
                .unwrap()
                .file_type()
                .is_symlink(),
            "synthetic input may not be a symlink"
        );
    }
    let bytes = fs::read(directory.join("input.kdbx")).unwrap();
    assert!(
        bytes.len() <= vault_kdbx::MAX_DATABASE_BYTES,
        "synthetic input exceeds cipher budget"
    );
    let targets =
        serde_json::from_slice(&fs::read(directory.join("targets.json")).unwrap()).unwrap();
    Some((bytes, targets, directory))
}
fn variant_seed(bytes: &[u8], root: Option<&Path>, name: &str) -> Vec<u8> {
    if let Some(root) = root {
        let path = root.join(name);
        assert!(
            !fs::symlink_metadata(&path)
                .unwrap()
                .file_type()
                .is_symlink(),
            "synthetic variant may not be a symlink"
        );
        return fs::read(path).unwrap();
    }
    let mut db =
        keepass::Database::parse(bytes, keepass::DatabaseKey::new().with_password(PASSWORD))
            .unwrap();
    match name {
        "disabled-bin.kdbx" => db.meta.recyclebin_enabled = Some(false),
        "first-bin.kdbx" => {
            db.meta.recyclebin_enabled = Some(true);
            db.meta.recyclebin_uuid = None;
        }
        _ => panic!("unknown fixed synthetic variant"),
    }
    let mut output = Vec::new();
    db.save(
        &mut output,
        keepass::DatabaseKey::new().with_password(PASSWORD),
    )
    .unwrap();
    output
}
thread_local! {
    static BEFORE_PROVIDER_ACTION: std::cell::RefCell<Option<Box<dyn FnOnce()>>> = const { std::cell::RefCell::new(None) };
}
struct Provider {
    vault: File,
    recovery: File,
    backup: File,
    fault: AtomicU32,
    requested_mask: AtomicU32,
    deny_backup: std::sync::atomic::AtomicBool,
}
unsafe extern "C" fn check(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn publish(_: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    unsafe { action(context) }
}
fn lease(file: &File) -> KlLocalScope {
    KlLocalScope {
        descriptor: file.as_raw_fd(),
        selected_file: std::ptr::null(),
        reserved: 0,
        callbacks: KlLocalCallbacks {
            context: std::ptr::null_mut(),
            check: Some(check),
            publish: Some(publish),
            io_denied: None,
        },
    }
}
unsafe extern "C" fn retain(raw: *mut c_void) {
    unsafe { Arc::increment_strong_count(raw.cast::<Provider>()) }
}
unsafe extern "C" fn release(raw: *mut c_void) {
    unsafe { Arc::decrement_strong_count(raw.cast::<Provider>()) }
}
unsafe extern "C" fn scopes(
    raw: *mut c_void,
    mask: u32,
    action: ScopeAction,
    context: *mut c_void,
) -> u32 {
    if !matches!(mask, 3 | 7) {
        return Status::InvalidArgument as u32;
    }
    let p = unsafe { &*raw.cast::<Provider>() };
    p.requested_mask.store(mask, Ordering::SeqCst);
    if let Some(inject) = BEFORE_PROVIDER_ACTION.with(|hook| hook.borrow_mut().take()) {
        inject();
    }
    if mask == 7 && p.deny_backup.load(Ordering::SeqCst) {
        return Status::BackupFailed as u32;
    }
    let backup = if mask == 7 {
        lease(&p.backup)
    } else {
        KlLocalScope {
            descriptor: -1,
            selected_file: std::ptr::null(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: None,
                publish: None,
                io_denied: None,
            },
        }
    };
    let result = unsafe { action(context, lease(&p.vault), lease(&p.recovery), backup) };
    match p.fault.load(Ordering::SeqCst) {
        1 => Status::StorageUnavailable as u32,
        2 => {
            let _ = unsafe { action(context, lease(&p.vault), lease(&p.recovery), backup) };
            result
        }
        _ => result,
    }
}
pub(super) struct Fixture {
    root: tempfile::TempDir,
    provider: Arc<Provider>,
    request: BridgeSafeSaveRequest,
}
impl Fixture {
    fn new(bytes: &[u8]) -> Self {
        Self::new_with_credentials(
            bytes,
            UnlockCredentials {
                password: Some(PASSWORD),
                keyfile: None,
            },
        )
    }
    pub(super) fn new_with_credentials(bytes: &[u8], credentials: UnlockCredentials<'_>) -> Self {
        let root = tempfile::tempdir().unwrap();
        for name in ["vault", "recovery", "backup"] {
            fs::create_dir(root.path().join(name)).unwrap();
            fs::set_permissions(root.path().join(name), fs::Permissions::from_mode(0o700)).unwrap();
        }
        fs::write(root.path().join("vault/synthetic.kdbx"), bytes).unwrap();
        let provider = Arc::new(Provider {
            vault: File::open(root.path().join("vault")).unwrap(),
            recovery: File::open(root.path().join("recovery")).unwrap(),
            backup: File::open(root.path().join("backup")).unwrap(),
            fault: AtomicU32::new(0),
            requested_mask: AtomicU32::new(0),
            deny_backup: std::sync::atomic::AtomicBool::new(false),
        });
        let host_handle = hosts().create().unwrap();
        let host = host(host_handle).unwrap();
        let token = host
            .unlock_with_credentials(&vault_kdbx::EditableKdbxCodec, bytes, credentials)
            .unwrap();
        let (fd, fence) = unsafe { scope(lease(&provider.vault)) }.unwrap();
        let file = AuthorizedFileState::new(fd, "synthetic.kdbx", &fence).unwrap();
        let observed = file
            .bind(fd, &fence)
            .unwrap()
            .read_snapshot("synthetic.kdbx")
            .unwrap();
        let binding = host.save_attach_formal(token, &observed).unwrap();
        let id = RecoveryId::new([29; 32]).unwrap();
        let (rfd, rfence) = unsafe { scope(lease(&provider.recovery)) }.unwrap();
        let recovery = RecoveryFileState::new(rfd, id, &rfence).unwrap();
        let (writer, _) = register(Context {
            host_handle,
            host,
            token,
            binding,
            file: file.into(),
            recovery,
            id,
            name: "synthetic.kdbx".into(),
        })
        .unwrap();
        let mut registration = 0;
        let port = KlSaveScopePort {
            abi_version: 2,
            reserved: 0,
            context: Arc::as_ptr(&provider).cast_mut().cast(),
            retain: Some(retain),
            release: Some(release),
            with_scopes: Some(scopes),
        };
        assert_eq!(
            unsafe {
                kl_local_save_port_register(
                    host_handle,
                    writer,
                    KlSessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    port,
                    &mut registration,
                )
            },
            0
        );
        Self {
            root,
            provider,
            request: BridgeSafeSaveRequest {
                host_handle,
                writer,
                session_handle: token.handle,
                epoch: token.epoch,
                registration,
            },
        }
    }
    pub(super) fn request(&self) -> BridgeSafeSaveRequest {
        BridgeSafeSaveRequest {
            host_handle: self.request.host_handle,
            writer: self.request.writer,
            session_handle: self.request.session_handle,
            epoch: self.request.epoch,
            registration: self.request.registration,
        }
    }
    fn query(&self) -> BridgeStructuralHistory {
        crate::api::query_structural_history(self.request()).unwrap()
    }
    fn save(&self, case: &str, phase: &str, revision: u64) {
        let state =
            crate::api::safe_save(self.request(), policy(), revision).unwrap_or_else(|error| {
                panic!("fixed synthetic structural case={case} phase={phase} save error={error:?}")
            });
        assert_eq!(state.phase, BridgeSavePhase::Clean);
        assert_eq!(state.revision, revision);
    }
    fn execute(&self, case: &str, direction: BridgeStructuralHistoryDirection) -> u64 {
        let state = self.query();
        let accepted = crate::api::execute_structural_history(
            self.request(),
            &state,
            direction,
            policy(),
        )
        .unwrap_or_else(|error| panic!("fixed synthetic structural case={case} direction={direction:?} execute error={error:?}"));
        assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
        assert_eq!(accepted.revision, state.revision + 1);
        accepted.revision
    }
    pub(super) fn bytes(&self) -> Vec<u8> {
        fs::read(self.root.path().join("vault/synthetic.kdbx")).unwrap()
    }
    pub(super) fn owner(&self) -> Arc<Context> {
        context(self.request.host_handle, self.request.writer).unwrap()
    }
    pub(super) fn deny_backup(&self, denied: bool) {
        self.provider.deny_backup.store(denied, Ordering::SeqCst);
    }
    pub(super) fn set_fault(&self, fault: u32) {
        self.provider.fault.store(fault, Ordering::SeqCst);
    }
    pub(super) fn reset_mask(&self) {
        self.provider.requested_mask.store(0, Ordering::SeqCst);
    }
    pub(super) fn requested_mask(&self) -> u32 {
        self.provider.requested_mask.load(Ordering::SeqCst)
    }
    pub(super) fn replace_original(&self, bytes: &[u8]) {
        fs::write(self.root.path().join("vault/synthetic.kdbx"), bytes).unwrap();
    }
    pub(super) fn recovery_blob(
        &self,
    ) -> Result<vault_application::save::RecoveryBlob, StorageError> {
        let c = self.owner();
        let (fd, fence) = unsafe { scope(lease(&self.provider.recovery)) }.unwrap();
        c.recovery.bind(fd, &fence)?.read()
    }
    pub(super) fn original_snapshot(&self) -> vault_application::storage::EncryptedSnapshot {
        let c = self.owner();
        let original = unsafe { OriginalScope::borrow(lease(&self.provider.vault)) }.unwrap();
        original.read(&c.file, &c.name).unwrap()
    }
    pub(super) fn backup_ciphers(&self) -> Vec<Vec<u8>> {
        fs::read_dir(self.root.path().join("backup"))
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.extension().is_some_and(|e| e == "kdbx"))
            .map(|p| fs::read(p).unwrap())
            .collect()
    }
    fn created_entry_order(&self, before: &BTreeSet<String>) -> Vec<String> {
        // Only fresh UUID mapping is exported; no actual field/model contents
        // are copied into the independent checker's expected state.
        let db = keepass::Database::parse(
            &self.bytes(),
            keepass::DatabaseKey::new().with_password(PASSWORD),
        )
        .unwrap();
        fn collect(
            group: keepass::db::GroupRef<'_>,
            before: &BTreeSet<String>,
            result: &mut Vec<String>,
        ) {
            for entry in group.entries() {
                let id = entry.id().uuid().to_string();
                if !before.contains(&id) {
                    result.push(id);
                }
            }
            for child in group.groups() {
                collect(child, before, result);
            }
        }
        let mut result = Vec::new();
        collect(db.root(), before, &mut result);
        result
    }
    fn ids(&self, groups: bool) -> BTreeSet<String> {
        let c = context(self.request.host_handle, self.request.writer).unwrap();
        if groups {
            c.host
                .groups(c.token, 0, 100)
                .unwrap()
                .groups
                .into_iter()
                .map(|g| g.id)
                .collect()
        } else {
            c.host
                .page(c.token, 0, 100)
                .unwrap()
                .entries
                .into_iter()
                .map(|e| e.id)
                .collect()
        }
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = kl_local_close(self.request.host_handle, self.request.writer);
        if let Ok(host) = hosts().remove(self.request.host_handle) {
            host.shutdown();
        }
        let _ = Arc::strong_count(&self.provider);
    }
}
fn policy() -> BridgeSafeSavePolicy {
    BridgeSafeSavePolicy {
        automatic_enabled: false,
        retention_limit: 12,
    }
}
fn entry(
    kind: BridgeEntryMutationKind,
    id: &str,
    target: Option<&str>,
    tags: &[&str],
) -> BridgeEntryMutation {
    BridgeEntryMutation {
        kind,
        id: id.into(),
        target_group: target.map(str::to_owned),
        tags: tags.iter().map(|s| (*s).to_owned()).collect(),
    }
}
fn stage(f: &Fixture, targets: &Targets, case: &str) -> u64 {
    let revision = f.query().revision;
    let entry_command = match case {
        "entry_move" | "batch_move" => Some((
            BridgeEntryMutationKind::Move,
            &targets.entry_primary,
            Some(targets.group_destination.as_str()),
            vec![],
        )),
        "entry_tags_add" | "batch_tags" => Some((
            BridgeEntryMutationKind::AddTags,
            &targets.entry_primary,
            None,
            vec!["shared", "undo-added"],
        )),
        "entry_tags_remove" => Some((
            BridgeEntryMutationKind::RemoveTags,
            &targets.entry_primary,
            None,
            vec!["shared", "absent"],
        )),
        "entry_trash" | "batch_trash" | "first_bin" => Some((
            BridgeEntryMutationKind::Trash,
            &targets.entry_primary,
            None,
            vec![],
        )),
        "entry_restore" | "disabled_bin_restore" => Some((
            BridgeEntryMutationKind::Restore,
            &targets.entry_recycled,
            None,
            vec![],
        )),
        "entry_copy" | "batch_copy" => Some((
            BridgeEntryMutationKind::Copy,
            &targets.entry_primary,
            None,
            vec![],
        )),
        _ => None,
    };
    let result = if let Some((kind, id, destination, tags)) = entry_command {
        let mut operations = vec![entry(kind, id, destination, &tags)];
        if case.starts_with("batch_") {
            operations.push(entry(kind, &targets.entry_secondary, destination, &tags));
        }
        crate::api::mutate_entries(f.request(), revision, operations, policy())
    } else {
        let (kind, id, parent, name) = match case {
            "group_create" => (
                BridgeGroupMutationKind::Create,
                None,
                Some(targets.group_source.clone()),
                Some("SYNTHETIC_UNDO_CREATED_GROUP".into()),
            ),
            "group_rename" => (
                BridgeGroupMutationKind::Rename,
                Some(targets.group_subject.clone()),
                None,
                Some("SYNTHETIC_UNDO_RENAMED_GROUP".into()),
            ),
            "group_move" => (
                BridgeGroupMutationKind::Move,
                Some(targets.group_subject.clone()),
                Some(targets.group_destination.clone()),
                None,
            ),
            "group_trash" => (
                BridgeGroupMutationKind::Trash,
                Some(targets.group_subject.clone()),
                None,
                None,
            ),
            "group_restore" | "disabled_bin_group_restore" => (
                BridgeGroupMutationKind::Restore,
                Some(targets.group_recycled.clone()),
                None,
                None,
            ),
            _ => panic!("unknown fixed synthetic action"),
        };
        crate::api::mutate_group(
            f.request(),
            revision,
            BridgeGroupMutation {
                kind,
                id,
                parent,
                name,
            },
            policy(),
        )
    }
    .unwrap_or_else(|error| {
        panic!("fixed synthetic structural case={case} forward error={error:?}")
    });
    assert_eq!(result.phase, BridgeSavePhase::Dirty);
    assert_eq!(result.revision, revision + 1);
    result.revision
}
fn output(directory: Option<&Path>, name: &str, bytes: &[u8]) {
    if let Some(directory) = directory {
        let path = directory.join(name);
        assert!(
            !fs::symlink_metadata(&path).is_ok_and(|m| m.file_type().is_symlink()),
            "synthetic output may not be a symlink"
        );
        fs::write(path, bytes).unwrap();
    }
}
fn case_directory(root: Option<&Path>, case: &str) -> Option<PathBuf> {
    root.map(|root| {
        let path = root.join(case);
        if !path.exists() {
            fs::create_dir(&path).unwrap();
        }
        assert!(
            !fs::symlink_metadata(&path)
                .unwrap()
                .file_type()
                .is_symlink(),
            "synthetic case may not be a symlink"
        );
        path
    })
}
#[test]
fn real_typed_structural_forward_save_undo_save_redo_save_matrix() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let external = external_seed();
    let (bytes, targets, root) = if let Some((bytes, targets, root)) = external {
        (bytes, targets, Some(root))
    } else {
        let (bytes, targets) = seed();
        (bytes, targets, None)
    };
    let cases = [
        "entry_move",
        "entry_tags_add",
        "entry_tags_remove",
        "entry_trash",
        "entry_restore",
        "entry_copy",
        "group_create",
        "group_rename",
        "group_move",
        "group_trash",
        "group_restore",
        "batch_move",
        "batch_tags",
        "batch_trash",
    ];
    let mut cases = cases.to_vec();
    cases.extend([
        "batch_copy",
        "disabled_bin_restore",
        "disabled_bin_group_restore",
        "first_bin",
    ]);
    for case in cases {
        let variant = match case {
            "disabled_bin_restore" | "disabled_bin_group_restore" => Some("disabled-bin.kdbx"),
            "first_bin" => Some("first-bin.kdbx"),
            _ => None,
        };
        let case_bytes = variant.map(|name| variant_seed(&bytes, root.as_deref(), name));
        let f = Fixture::new(case_bytes.as_deref().unwrap_or(&bytes));
        let directory = case_directory(root.as_deref(), case);
        let directory = directory.as_deref();
        output(directory, "before.kdbx", &f.bytes());
        let before_entries = f.ids(false);
        let before_groups = f.ids(true);
        let accepted = stage(&f, &targets, case);
        f.save(case, "forward", accepted);
        let created_entries = f.created_entry_order(&before_entries);
        let created_groups: Vec<_> = f.ids(true).difference(&before_groups).cloned().collect();
        output(directory, "forward.kdbx", &f.bytes());
        assert!(f.query().can_undo && !f.query().pending);
        let undone = f.execute(case, BridgeStructuralHistoryDirection::Undo);
        f.save(case, "undo", undone);
        output(directory, "undo.kdbx", &f.bytes());
        assert!(f.query().can_redo);
        let redone = f.execute(case, BridgeStructuralHistoryDirection::Redo);
        f.save(case, "redo", redone);
        output(directory, "redo.kdbx", &f.bytes());
        assert!(f.query().can_undo);
        output(
            directory,
            "mapping.json",
            &serde_json::to_vec_pretty(&serde_json::json!({ "case":case, "created_entry_ids":created_entries, "created_group_ids":created_groups,
            "forward_revision":accepted, "undo_revision":undone, "redo_revision":redone }))
            .unwrap(),
        );
    }
    let f = Fixture::new(&bytes);
    let directory = case_directory(root.as_deref(), "multi_step");
    let directory = directory.as_deref();
    output(directory, "before.kdbx", &f.bytes());
    let multi_before_entries = f.ids(false);
    for (i, case) in ["entry_move", "entry_tags_add", "entry_copy"]
        .iter()
        .enumerate()
    {
        let revision = stage(&f, &targets, case);
        f.save("multi_step", "forward", revision);
        output(directory, &format!("forward-{}.kdbx", i + 1), &f.bytes());
    }
    let multi_created = f.created_entry_order(&multi_before_entries);
    output(directory, "mapping.json", &serde_json::to_vec_pretty(&serde_json::json!({"case":"multi_step", "created_entry_ids":multi_created, "created_group_ids":[]})).unwrap());
    for i in 1..=3 {
        let revision = f.execute(
            &format!("multi_step/undo-{i}"),
            BridgeStructuralHistoryDirection::Undo,
        );
        f.save("multi_step", "undo", revision);
        output(directory, &format!("undo-{i}.kdbx"), &f.bytes());
    }
    for i in 1..=3 {
        let revision = f.execute(
            &format!("multi_step/redo-{i}"),
            BridgeStructuralHistoryDirection::Redo,
        );
        f.save("multi_step", "redo", revision);
        output(directory, &format!("redo-{i}.kdbx"), &f.bytes());
    }
    let f = Fixture::new(&bytes);
    let revision = stage(&f, &targets, "entry_move");
    f.save("external_rewrite", "forward", revision);
    let state = f.query();
    let before = f.bytes();
    // A valid independently written older KDBX is still an external rewrite.
    fs::write(f.root.path().join("vault/synthetic.kdbx"), &bytes).unwrap();
    let blocked = crate::api::execute_structural_history(
        f.request(),
        &state,
        BridgeStructuralHistoryDirection::Undo,
        policy(),
    );
    assert!(
        matches!(blocked, Err(BridgeSaveError::ExternalModification)),
        "external rewrite was not blocked"
    );
    assert!(f.bytes() == bytes, "external cipher was overwritten");
    let context = f.owner();
    assert!(context.host.session_save_conflicted(context.token).unwrap());
    assert_eq!(f.query().cursor, state.cursor);
    let directory = case_directory(root.as_deref(), "external_rewrite");
    let directory = directory.as_deref();
    output(directory, "before-external.kdbx", &before);
    output(directory, "after-external.kdbx", &f.bytes());
    output(
        directory,
        "result.json",
        b"{\"blocked\":true,\"cipher_unchanged\":true}\n",
    );
}

#[test]
fn structural_history_query_rejects_lock_revoke_and_close_after_metadata_read() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, _) = seed();
    for action in ["lock", "revoke", "close"] {
        let f = Fixture::new(&bytes);
        let c = context(f.request.host_handle, f.request.writer).unwrap();
        let host_handle = f.request.host_handle;
        let writer = f.request.writer;
        let authority = c.host.save_status(c.binding).unwrap().authority;
        super::structural_history::AFTER_QUERY_READ.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || match action {
                "lock" => {
                    c.host.lock(c.token.handle).unwrap();
                }
                "revoke" => assert_eq!(kl_local_revoke(host_handle, writer, authority), 0),
                "close" => assert_eq!(kl_local_close(host_handle, writer), 0),
                _ => unreachable!(),
            }));
        });
        let result = crate::api::query_structural_history(f.request());
        assert!(
            matches!(
                result,
                Err(BridgeSaveError::Locked
                    | BridgeSaveError::StaleEpoch
                    | BridgeSaveError::InvalidHandle)
            ),
            "structural metadata query accepted a withdrawn lifecycle result"
        );
    }
}

#[test]
fn scoped_structural_history_rejects_revision_changed_during_scope_cleanup() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    let f = Fixture::new(&bytes);
    let request = f.request();
    let c = context(request.host_handle, request.writer).unwrap();
    let result = futures::executor::block_on(read_structural_history_scoped(
        BridgeAttachmentRetirementScope {
            host: request.host_handle,
            session: request.session_handle,
            epoch: request.epoch,
        },
        || {
            Box::pin(std::future::ready(BridgeSaveScopeReply {
                request: Some(request),
                failure: None,
            }))
        },
        move || {
            c.host
                .edit_title(c.token, c.binding, &targets.entry_primary, "synthetic changed")
                .unwrap();
            Box::pin(std::future::ready(true))
        },
        || Box::pin(std::future::ready(true)),
    ));
    assert!(matches!(result, Err(BridgeSaveError::Conflict)));
}

#[test]
fn verified_structural_commits_survive_transport_failure_and_same_revision_retry_without_replay() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    for fault in [1, 2] {
        let f = Fixture::new(&bytes);
        let accepted = stage(&f, &targets, "entry_move");
        let before_commit = f.query();
        f.provider.fault.store(fault, Ordering::SeqCst);
        assert!(
            matches!(
                crate::api::safe_save(f.request(), policy(), accepted),
                Err(BridgeSaveError::CommitUncertain)
            ),
            "post-commit transport failure must remain uncertain to the caller"
        );
        let confirmed = f.query();
        assert!(!confirmed.pending && confirmed.can_undo && !confirmed.can_redo);
        assert_eq!(confirmed.cursor, before_commit.cursor + 1);
        let committed_cipher = f.bytes();
        f.provider.fault.store(0, Ordering::SeqCst);
        f.provider.deny_backup.store(true, Ordering::SeqCst);
        let retry = crate::api::safe_save(
            f.request(),
            BridgeSafeSavePolicy {
                automatic_enabled: true,
                retention_limit: 12,
            },
            accepted,
        )
        .unwrap();
        assert_eq!(retry.phase, BridgeSavePhase::Clean);
        assert_eq!(retry.revision, accepted);
        assert_eq!(f.provider.requested_mask.load(Ordering::SeqCst), 3);
        assert!(
            f.bytes() == committed_cipher,
            "clean retry rewrote encrypted original"
        );
        assert_eq!(f.query().cursor, confirmed.cursor);
        assert_eq!(
            fs::read_dir(f.root.path().join("backup")).unwrap().count(),
            0
        );
        let inverse_revision = f.execute(
            "transport_confirmation",
            BridgeStructuralHistoryDirection::Undo,
        );
        let pending_inverse = f.query();
        f.provider.fault.store(fault, Ordering::SeqCst);
        assert!(matches!(
            crate::api::safe_save(f.request(), policy(), inverse_revision),
            Err(BridgeSaveError::CommitUncertain)
        ));
        let inverse_confirmed = f.query();
        assert!(
            inverse_confirmed.can_redo && !inverse_confirmed.can_undo && !inverse_confirmed.pending
        );
        assert_eq!(inverse_confirmed.cursor, pending_inverse.cursor + 1);
        let inverse_cipher = f.bytes();
        f.provider.fault.store(0, Ordering::SeqCst);
        let retry = crate::api::safe_save(
            f.request(),
            BridgeSafeSavePolicy {
                automatic_enabled: true,
                retention_limit: 12,
            },
            inverse_revision,
        )
        .unwrap();
        assert_eq!(retry.phase, BridgeSavePhase::Clean);
        assert!(
            f.bytes() == inverse_cipher,
            "inverse confirmation replayed the inverse transaction"
        );
        assert_eq!(f.query().cursor, inverse_confirmed.cursor);
        assert!(f.query().can_redo && !f.query().can_undo);
        assert_eq!(f.provider.requested_mask.load(Ordering::SeqCst), 3);
    }
}

#[test]
fn invalid_permanent_entry_delete_refuses_backup_before_mutation() {
    use crate::api::{BridgeEntryMutation, BridgeEntryMutationKind, mutate_entries};

    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    let f = Fixture::new(&bytes);
    f.reset_mask();
    let result = mutate_entries(
        f.request(),
        0,
        vec![BridgeEntryMutation {
            kind: BridgeEntryMutationKind::Delete,
            id: targets.entry_primary,
            target_group: None,
            tags: Vec::new(),
        }],
        policy(),
    );
    assert!(matches!(result, Err(BridgeSaveError::InvalidArgument)));
    assert_eq!(f.requested_mask(), 0);
    assert!(f.bytes() == bytes);
}

#[test]
fn a_second_clear_of_the_recycle_bin_borrows_no_backup_or_recovery_scope() {
    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let (bytes, _) = seed();
    let f = Fixture::new(&bytes);
    let clear = |revision| crate::api::empty_recycle_bin(f.request(), revision, policy());
    let accepted = clear(0).unwrap();
    f.save("clear-recycle-bin", "first-clear", accepted.revision);
    let saved = f.bytes();
    f.reset_mask();

    assert!(matches!(clear(accepted.revision), Err(BridgeSaveError::InvalidArgument)));
    assert_eq!(f.requested_mask(), 0);
    assert!(f.bytes() == saved);
    assert_eq!(crate::api::query_save_state(f.request()).unwrap().revision, accepted.revision);
}

#[test]
fn typed_history_mutation_refuses_recycled_entries_without_backup_or_candidate() {
    use crate::api::{BridgeEntryContentMutation, BridgeEntryContentMutationKind, mutate_entry_content};

    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    let f = Fixture::new(&bytes);
    for kind in [BridgeEntryContentMutationKind::RestoreHistory, BridgeEntryContentMutationKind::DeleteHistory] {
        f.reset_mask();
        let result = mutate_entry_content(
            f.request(),
            0,
            BridgeEntryContentMutation {
                kind,
                id: targets.entry_recycled.clone(),
                index: Some(0),
                name: None,
            },
            policy(),
        );
        assert!(matches!(result, Err(BridgeSaveError::InvalidArgument)));
        assert_eq!(f.requested_mask(), 0);
        assert!(f.bytes() == bytes);
    }
    assert_eq!(crate::api::query_save_state(f.request()).unwrap().revision, 0);
}

#[test]
fn pending_save_routes_external_conflict_without_attempting_to_write() {
    use crate::api::{BridgeEditingSessionIdentity, BridgeSubmittedSaveResult, finish_submitted_save};

    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    let f = Fixture::new(&bytes);
    let revision = stage(&f, &targets, "entry_move");
    let context = f.owner();
    context.host.record_save_conflict(context.token).unwrap();
    let result = futures::executor::block_on(finish_submitted_save(
        Some(BridgeEditingSessionIdentity {
            host: f.request().host_handle,
            session: context.token.handle,
            epoch: context.token.epoch,
        }),
        true,
        Some(revision),
        None,
        |state| Box::pin(async move {
            assert!(state.dirty);
            true
        }),
        |_| panic!("a recorded conflict must not retry the save"),
        || Box::pin(async { true }),
        || Box::pin(async { true }),
    )).unwrap();
    assert!(matches!(result, BridgeSubmittedSaveResult::Cancelled));
    assert!(f.bytes() == bytes);
    assert_eq!(context.host.session_revision(context.token).unwrap(), revision);
}

#[test]
fn clean_confirmation_rejects_external_cipher_change_and_newer_candidate() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    let f = Fixture::new(&bytes);
    let revision = stage(&f, &targets, "entry_move");
    f.save("confirmation", "forward", revision);
    let cursor = f.query().cursor;
    let saved_cipher = f.bytes();
    let original = f.root.path().join("vault/synthetic.kdbx");
    fs::write(&original, &bytes).unwrap();
    assert!(matches!(
        crate::api::safe_save(f.request(), policy(), revision),
        Err(BridgeSaveError::ExternalModification)
    ));
    assert!(
        f.bytes() == bytes,
        "clean confirmation overwrote external file"
    );
    let context = f.owner();
    assert!(context.host.session_save_conflicted(context.token).unwrap());
    assert_eq!(f.query().cursor, cursor);
    fs::write(&original, &saved_cipher).unwrap();
    assert!(matches!(
        crate::api::safe_save(f.request(), policy(), revision),
        Err(BridgeSaveError::ExternalModification)
    ));
    let f = Fixture::new(&bytes);
    let revision = stage(&f, &targets, "entry_move");
    f.save("confirmation", "forward", revision);
    let cipher = f.bytes();
    let newer = stage(&f, &targets, "entry_tags_add");
    assert_eq!(newer, revision + 1);
    let cursor = f.query().cursor;
    assert!(matches!(
        crate::api::safe_save(f.request(), policy(), revision),
        Err(BridgeSaveError::Conflict)
    ));
    assert!(
        f.bytes() == cipher,
        "confirmation saved an unconfirmed newer candidate"
    );
    assert_eq!(f.query().cursor, cursor);
}

#[test]
fn initially_clean_confirmation_cannot_fall_back_to_saving_an_interleaved_candidate() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    let f = Fixture::new(&bytes);
    let revision = stage(&f, &targets, "entry_move");
    f.save("confirmation_race", "forward", revision);
    let cipher = f.bytes();
    let current = context(f.request.host_handle, f.request.writer).unwrap();
    let provider = f.provider.clone();
    let id = targets.entry_primary.clone();
    BEFORE_PROVIDER_ACTION.with(|hook| {
        *hook.borrow_mut() = Some(Box::new(move || {
            let tags = vec!["interleaved".to_owned()];
            unsafe {
                mutate_command(
                    &current,
                    lease(&provider.recovery),
                    vault_domain::VaultMutation::AddTags {
                        id: &id,
                        tags: &tags,
                    },
                )
            }
            .unwrap();
        }))
    });
    f.provider.deny_backup.store(true, Ordering::SeqCst);
    assert!(matches!(
        crate::api::safe_save(
            f.request(),
            BridgeSafeSavePolicy {
                automatic_enabled: true,
                retention_limit: 12
            },
            revision
        ),
        Err(BridgeSaveError::Conflict)
    ));
    assert!(
        f.bytes() == cipher,
        "clean confirmation saved an interleaved candidate"
    );
    assert_eq!(f.query().revision, revision + 1);
    assert!(f.query().pending);
    assert_eq!(f.provider.requested_mask.load(Ordering::SeqCst), 3);
    assert_eq!(
        fs::read_dir(f.root.path().join("backup")).unwrap().count(),
        0
    );
}

#[test]
fn genuinely_uncertain_save_cannot_use_clean_confirmation_or_advance_history() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (bytes, targets) = seed();
    let f = Fixture::new(&bytes);
    let revision = stage(&f, &targets, "entry_move");
    let c = context(f.request.host_handle, f.request.writer).unwrap();
    let (fd, fence) = unsafe { scope(lease(&f.provider.recovery)) }.unwrap();
    let blob = c.recovery.bind(fd, &fence).unwrap().read().unwrap();
    let plan = c
        .host
        .save_prepare_recovery_revision(c.token, c.binding, &blob, revision)
        .unwrap();
    c.host.save_begin(plan.ticket).unwrap();
    c.host
        .save_complete(
            plan.ticket,
            CommitOutcome::Failed(StorageError::CommitUncertain),
        )
        .unwrap();
    let before = f.query();
    assert!(before.pending && !before.can_undo && !before.can_redo);
    let original = unsafe { OriginalScope::borrow(lease(&f.provider.vault)) }.unwrap();
    let observed = original.read(&c.file, &c.name).unwrap();
    assert!(matches!(
        c.host.save_confirm_clean(
            c.token,
            c.binding,
            c.host.save_status(c.binding).unwrap().authority,
            revision,
            &observed
        ),
        Err(CoreError::Conflict)
    ));
    assert!(crate::api::safe_save(f.request(), policy(), revision).is_err());
    assert_eq!(
        c.host.save_status(c.binding).unwrap().phase,
        SavePhase::Uncertain
    );
    assert!(
        f.bytes() == bytes,
        "uncertain path wrote an unconfirmed candidate"
    );
    assert_eq!(f.query().cursor, before.cursor);
    assert!(f.query().pending);
}

#[path = "restore_unlock_tests.rs"]
mod restore_unlock_tests;
