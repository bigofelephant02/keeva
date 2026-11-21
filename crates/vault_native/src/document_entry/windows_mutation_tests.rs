//! Windows-hosted qualification of shared mutations with synthetic vaults only.
use super::windows_save_scope;
use crate::api::*;
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
};
use std::{fs, path::Path};
use vault_application::UnlockCredentials;

#[test]
fn windows_shared_commands_save_and_open_in_an_independent_client() {
    let _gate = crate::ABI_TEST_GATE.lock().unwrap();
    for minor in [0, 1] {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("synthetic.kdbx");
        let recovery = directory.path().join("Recovery");
        fs::create_dir(&recovery).unwrap();
        let mut database = Database::new();
        database.config.version = DatabaseVersion::KDB4(minor);
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        database
            .save(
                &mut fs::File::create_new(&path).unwrap(),
                DatabaseKey::new().with_password("fixture-only"),
            )
            .unwrap();
        let original = fs::read(&path).unwrap();
        let path = path.canonicalize().unwrap();
        let owner = create_document_host().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let source = super::open(owner, path.to_str().unwrap()).unwrap();
        adopt_vault_source(owner, source, None).unwrap();
        let token = host
            .unlock_source(
                &vault_kdbx::EditableKdbxCodec,
                source,
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        let request = writer(owner, source, token, &path, directory.path());
        let binding = request.writer;
        let policy = BridgeSafeSavePolicy {
            automatic_enabled: false,
            retention_limit: 4,
        };
        let policy = || BridgeSafeSavePolicy { ..policy };
        let request = || BridgeSafeSaveRequest { ..request };
        let state = mutate_group(
            request(),
            0,
            BridgeGroupMutation {
                kind: BridgeGroupMutationKind::Create,
                name: Some("Synthetic Windows group".into()),
                id: None,
                parent: None,
            },
            policy(),
        )
        .unwrap();
        assert_eq!(state.phase, BridgeSavePhase::Dirty);
        assert_eq!(fs::read(&path).unwrap(), original);
        assert_eq!(query_save_state(request()).unwrap().revision, 1);
        let state = safe_save(request(), policy(), 1).unwrap();
        assert_eq!(state.phase, BridgeSavePhase::Clean);
        windows_save_scope::refresh_registered(owner, binding, token.handle, token.epoch, 1)
            .unwrap();
        let history = query_structural_history(request()).unwrap();
        assert!(history.can_undo);
        let undone = execute_structural_history(
            request(),
            &history,
            BridgeStructuralHistoryDirection::Undo,
            policy(),
        )
        .unwrap();
        assert_eq!(undone.phase, BridgeSavePhase::Dirty);
        assert_eq!(
            safe_save(request(), policy(), 2).unwrap().phase,
            BridgeSavePhase::Clean
        );
        windows_save_scope::refresh_registered(owner, binding, token.handle, token.epoch, 2)
            .unwrap();
        assert!(query_structural_history(request()).unwrap().can_redo);
        #[cfg(feature = "windows-local-write")]
        {
            let state = mutate_group(
                request(),
                2,
                BridgeGroupMutation {
                    kind: BridgeGroupMutationKind::Create,
                    name: Some("Synthetic renewed group".into()),
                    id: None,
                    parent: None,
                },
                policy(),
            )
            .unwrap();
            assert_eq!(state.phase, BridgeSavePhase::Dirty);
            let renewed = renew_dirty_writer(owner, token, &path, directory.path(), binding);
            assert_eq!(safe_save(renewed, policy(), 3).unwrap().saved_revision, 3);
        }
        if let Some(client) = std::env::var_os("KEELUNE_KEEPASSXC_CLI") {
            super::run_windows_keepassxc(&client, "db-info", &path, &[]);
        }
        close_document_host(owner).unwrap();
    }
}

#[cfg(feature = "windows-local-write")]
fn renew_dirty_writer(
    owner: u64,
    token: vault_application::SessionToken,
    path: &Path,
    root: &Path,
    writer: u64,
) -> BridgeSafeSaveRequest {
    use super::windows_save_scope::{self, ActivePublication};
    use std::sync::Arc;
    let host = crate::hosts().get(owner).unwrap();
    let old = windows_save_scope::request_for_session(owner, token).unwrap();
    let before = host.save_status(writer).unwrap();
    host.save_revoke_authority(writer, before.authority)
        .unwrap();
    assert!(windows_save_scope::request_for_session(owner, token).is_err());
    let prepare = || {
        let (source, previous) = windows_save_scope::editing_identity(owner, token, path).unwrap();
        assert_eq!(previous.unwrap().0, writer);
        let publication = Arc::new(ActivePublication::default());
        let transaction = windows_save_scope::open_save_transaction(path, &publication).unwrap();
        let registration = windows_save_scope::register_restore(
            owner,
            source,
            path.to_owned(),
            root.join("Recovery"),
            root.to_owned(),
            publication,
            transaction,
        )
        .unwrap();
        windows_save_scope::authorize_editing(
            owner,
            source,
            registration,
            token,
            before.revision,
            previous,
        )
        .unwrap()
    };
    let cancelled = prepare();
    assert_ne!(cancelled.authority, before.authority);
    windows_save_scope::abandon_editing(owner, token, writer, cancelled.authority, true).unwrap();
    assert!(windows_save_scope::request_for_session(owner, token).is_err());
    let renewed = prepare();
    assert_ne!(renewed.authority, cancelled.authority);
    assert_eq!(renewed.revision, before.revision);
    assert_eq!(renewed.saved_revision, before.saved_revision);
    for claim in [false, true] {
        windows_save_scope::confirm_editing(
            owner,
            renewed.source,
            renewed.registration,
            token,
            writer,
            renewed.authority,
            claim,
        )
        .unwrap();
    }
    assert!(matches!(
        query_save_state(old),
        Err(BridgeSaveError::InvalidHandle)
    ));
    windows_save_scope::request_for_session(owner, token).unwrap()
}

fn writer(
    owner: u64,
    source: u64,
    token: vault_application::SessionToken,
    path: &Path,
    app_data: &Path,
) -> BridgeSafeSaveRequest {
    #[cfg(all(
        feature = "windows-local-write",
        not(feature = "windows-write-acceptance")
    ))]
    {
        let selected = path.to_str().unwrap().as_bytes();
        let root = app_data.to_str().unwrap().as_bytes();
        let mut registration = 0;
        assert_eq!(
            unsafe {
                crate::windows_save_bridge::kl_windows_prepare_restore(
                    owner,
                    source,
                    selected.as_ptr(),
                    selected.len(),
                    root.as_ptr(),
                    root.len(),
                    &mut registration,
                )
            },
            0
        );
        assert!(matches!(
            authorize_vault_editing(
                owner,
                source,
                registration,
                token.handle,
                token.epoch,
                0,
                None,
                None,
            ),
            Err(BridgeEditingAuthorizationError::StorageUnavailable)
        ));
        let authorized =
            windows_save_scope::authorize_editing(owner, source, registration, token, 0, None)
                .unwrap();
        assert!(matches!(
            windows_save_scope::confirm_editing(
                owner, source, registration, token, authorized.writer, authorized.authority, true,
            ),
            Err(crate::Status::StaleEpoch)
        ));
        for claim in [false, true] {
            windows_save_scope::confirm_editing(
                owner,
                source,
                registration,
                token,
                authorized.writer,
                authorized.authority,
                claim,
            )
            .unwrap();
        }
        assert_eq!(
            crate::windows_save_bridge::kl_windows_close_restore(owner, registration),
            crate::Status::InvalidHandle as u32
        );
        windows_save_scope::request_for_session(owner, token).unwrap()
    }
    #[cfg(not(all(
        feature = "windows-local-write",
        not(feature = "windows-write-acceptance")
    )))]
    {
        use super::windows_save_scope::{ActivePublication, SaveRegistration};
        use crate::safe_save_flow::SaveFlow;
        use std::sync::Arc;
        let host = crate::hosts().get(owner).unwrap();
        let publication = Arc::new(ActivePublication::default());
        let transaction = windows_save_scope::open_save_transaction(path, &publication).unwrap();
        let (binding, _) = windows_save_scope::bind_selected_editing(
            owner,
            token,
            source,
            path,
            transaction.as_ref(),
            None,
        )
        .unwrap();
        let flow = SaveFlow {
            host: &host,
            token,
            binding,
            authority: host.save_status(binding).unwrap().authority,
            revision: 0,
            initially_clean: true,
            automatic_backup: false,
        };
        let scope = SaveRegistration::new(
            owner,
            path.to_owned(),
            transaction,
            publication,
            source,
            app_data.to_owned(),
            app_data.join("Recovery"),
            &flow,
        )
        .unwrap();
        windows_save_scope::register(scope).unwrap()
    }
}

#[cfg(feature = "windows-local-write")]
#[test]
fn windows_readonly_file_unlocks_without_a_writer() {
    let _gate = crate::ABI_TEST_GATE.lock().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("synthetic.kdbx");
    let mut database = Database::new();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    database
        .save(
            &mut fs::File::create_new(&path).unwrap(),
            DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
    let owner = create_document_host().unwrap();
    let read = |readonly| {
        let mut permissions = fs::metadata(&path).unwrap().permissions();
        permissions.set_readonly(readonly);
        fs::set_permissions(&path, permissions).unwrap();
        super::open(owner, path.to_str().unwrap()).unwrap()
    };
    let file_write_hint = || {
        let selected = path.to_str().unwrap().as_bytes();
        let mut writable = 0;
        assert_eq!(
            unsafe {
                crate::windows_save_bridge::kl_windows_document_write_available(
                    selected.as_ptr(),
                    selected.len(),
                    &mut writable,
                )
            },
            0
        );
        writable == 1
    };
    let writable_source = read(false);
    assert!(super::windows_source_can_write(owner, writable_source));
    assert!(file_write_hint());
    let source = read(true);
    assert!(!file_write_hint());
    let attempt = prepare_unlock_attempt(owner, source).unwrap();
    let session = unlock_vault(owner, source, "fixture-only".into(), true, attempt).unwrap();
    assert!(!session.editable);
    close_unlock_attempt(owner, source, attempt).unwrap();
    close_document_host(owner).unwrap();
    read_permissions_for_cleanup(&path);
}

#[cfg(feature = "windows-local-write")]
#[allow(clippy::permissions_set_readonly_false)]
fn read_permissions_for_cleanup(path: &std::path::Path) {
    let mut permissions = fs::metadata(path).unwrap().permissions();
    permissions.set_readonly(false);
    fs::set_permissions(path, permissions).unwrap();
}
