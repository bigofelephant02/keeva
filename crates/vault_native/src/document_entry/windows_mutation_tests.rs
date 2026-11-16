//! Windows-hosted qualification of shared mutations with synthetic vaults only.
use super::windows_save_scope::{self, ActivePublication, SaveRegistration};
use crate::{api::*, safe_save_flow::SaveFlow};
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
};
use std::{fs, sync::Arc};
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
        let publication = Arc::new(ActivePublication::default());
        let transaction = windows_save_scope::open_save_transaction(&path, &publication).unwrap();
        let (binding, _) = windows_save_scope::bind_selected_editing(
            owner,
            token,
            source,
            &path,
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
            path.clone(),
            transaction,
            publication,
            source,
            directory.path().to_owned(),
            recovery,
            &flow,
        )
        .unwrap();
        let request = windows_save_scope::register(scope).unwrap();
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
                tags: None,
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
            1,
            history.cursor,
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
        if let Some(client) = std::env::var_os("KEELUNE_KEEPASSXC_CLI") {
            super::run_windows_keepassxc(&client, "db-info", &path, &[]);
        }
        close_document_host(owner).unwrap();
    }
}

#[cfg(feature = "windows-write-acceptance")]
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
    let writable_source = read(false);
    assert!(super::windows_source_can_write(owner, writable_source));
    let source = read(true);
    let attempt = prepare_unlock_attempt(owner, source).unwrap();
    let session = unlock_vault(owner, source, "fixture-only".into(), true, attempt).unwrap();
    assert!(!session.editable);
    close_unlock_attempt(owner, source, attempt).unwrap();
    close_document_host(owner).unwrap();
    read_permissions_for_cleanup(&path);
}

#[cfg(feature = "windows-write-acceptance")]
fn read_permissions_for_cleanup(path: &std::path::Path) {
    let mut permissions = fs::metadata(path).unwrap().permissions();
    permissions.set_readonly(false);
    fs::set_permissions(path, permissions).unwrap();
}
