//! End-to-end facade test exercising FRB APIs through the real `HostRuntime`
//! and `CPlatformAdapter` (`keeva_host_init` / `keeva_host_complete_op`).
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
};
use keeva_facade::api::{
    access::*, menu::*, session::*, vault::UnavailableReasonView, workspace::*, workspace_draft::*,
};
use keeva_facade::c_api::{
    KEEVA_HOST_ABI_VERSION, KeevaPlatformVTable, keeva_host_begin_close_coordination,
    keeva_host_complete_op, keeva_host_init, keeva_host_report_window_close_result,
    keeva_host_shutdown,
};
use std::{
    collections::HashMap,
    ffi::{CStr, CString, c_char, c_void},
    fs::{self, File},
    io::Read,
    path::{Path, PathBuf},
    ptr,
    sync::{Mutex, OnceLock, mpsc},
    thread,
    time::Duration,
};

const OP_OK: u32 = 0;
const OP_ERR_PERMISSION_DENIED: u32 = 2;
const OP_ERR_TOO_LARGE: u32 = 4;

fn host_file_identity(path: &Path, metadata: &fs::Metadata) -> serde_json::Value {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        let _ = path;
        serde_json::json!({
            "scope": metadata.dev().to_string(),
            "value": metadata.ino().to_string(),
        })
    }
    #[cfg(not(unix))]
    {
        let _ = metadata;
        serde_json::json!({
            "scope": "path",
            "value": fs::canonicalize(path)
                .unwrap_or_else(|_| path.to_path_buf())
                .to_string_lossy()
                .into_owned(),
        })
    }
}

struct MockHostState {
    pick: Option<PathBuf>,
    omit_display_name: bool,
    refs: HashMap<String, PathBuf>,
    sequence: usize,
    deny_next_access: bool,
    status_tx: mpsc::Sender<Option<serde_json::Value>>,
    close_prompt_tx: mpsc::Sender<(String, String, u32)>,
}

static MOCK_HOST: OnceLock<Mutex<MockHostState>> = OnceLock::new();

fn mock_state() -> &'static Mutex<MockHostState> {
    MOCK_HOST.get().expect("mock host initialized")
}

fn cstr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .unwrap_or_default()
        .to_owned()
}

fn complete_ok(op_id: u64, payload: Vec<u8>) {
    let ptr = if payload.is_empty() {
        ptr::null()
    } else {
        payload.as_ptr()
    };
    unsafe { keeva_host_complete_op(op_id, OP_OK, ptr, payload.len(), ptr::null(), 0) };
}

fn complete_err(op_id: u64, status: u32) {
    unsafe { keeva_host_complete_op(op_id, status, ptr::null(), 0, ptr::null(), 0) };
}

unsafe extern "C" fn cb_keychain_list(_: *mut c_void, op_id: u64) {
    thread::spawn(move || complete_ok(op_id, b"[]".to_vec()));
}

unsafe extern "C" fn cb_biometric_capability(_: *mut c_void, op_id: u64) {
    thread::spawn(move || complete_ok(op_id, b"touchId".to_vec()));
}

unsafe extern "C" fn cb_pick_open_file(_: *mut c_void, op_id: u64, _: *const c_char) {
    thread::spawn(move || {
        let payload = {
            let mut s = mock_state().lock().unwrap();
            s.pick.take().map(|path| {
                s.sequence += 1;
                let reference = s.sequence.to_string();
                let display_name = if s.omit_display_name {
                    None
                } else {
                    Some(path.file_name().unwrap().to_str().unwrap().to_owned())
                };
                s.refs.insert(reference.clone(), path);
                serde_json::to_vec(&serde_json::json!({
                    "reference": reference,
                    "display_name": display_name,
                    "directory": serde_json::Value::Null,
                    "writable": true,
                }))
                .unwrap()
            })
        };
        complete_ok(op_id, payload.unwrap_or_default());
    });
}

unsafe extern "C" fn cb_read_file(
    _: *mut c_void,
    op_id: u64,
    reference: *const c_char,
    max_bytes: u64,
) {
    let reference = cstr_to_string(reference);
    thread::spawn(move || {
        let (denied, path) = {
            let mut s = mock_state().lock().unwrap();
            let denied = std::mem::take(&mut s.deny_next_access);
            let path = s.refs.get(&reference).cloned();
            (denied, path)
        };
        if denied {
            complete_err(op_id, OP_ERR_PERMISSION_DENIED);
            return;
        }
        let path = path.expect("reference exists");
        let file = File::open(&path).unwrap();
        let metadata = file.metadata().unwrap();
        let mut bytes = Vec::new();
        file.take(max_bytes + 1).read_to_end(&mut bytes).unwrap();
        if bytes.len() as u64 > max_bytes {
            complete_err(op_id, OP_ERR_TOO_LARGE);
            return;
        }
        let meta = serde_json::to_vec(&serde_json::json!({
            "identity": host_file_identity(&path, &metadata),
            "writable": true,
        }))
        .unwrap();
        let mut payload = Vec::with_capacity(4 + meta.len() + bytes.len());
        payload.extend_from_slice(&(meta.len() as u32).to_le_bytes());
        payload.extend_from_slice(&meta);
        payload.extend_from_slice(&bytes);
        complete_ok(op_id, payload);
    });
}

unsafe extern "C" fn cb_release_reference(_: *mut c_void, reference: *const c_char) {
    let reference = cstr_to_string(reference);
    let mut s = mock_state().lock().unwrap();
    assert!(
        s.refs.remove(&reference).is_some(),
        "a reference must be released once"
    );
}

unsafe extern "C" fn cb_set_status_item(_: *mut c_void, json: *const c_char) {
    let item = if json.is_null() {
        None
    } else {
        Some(serde_json::from_str(&cstr_to_string(json)).unwrap())
    };
    let _ = mock_state().lock().unwrap().status_tx.send(item);
}

unsafe extern "C" fn cb_prompt_window_close(
    _: *mut c_void,
    request_id: *const c_char,
    window_id: *const c_char,
    scope: u32,
) {
    let req = cstr_to_string(request_id);
    let win = cstr_to_string(window_id);
    let _ = mock_state()
        .lock()
        .unwrap()
        .close_prompt_tx
        .send((req, win, scope));
}

unsafe extern "C" fn cb_noop_str(_: *mut c_void, _: *const c_char) {}

fn wait_for_status(
    rx: &mpsc::Receiver<Option<serde_json::Value>>,
    pred: impl Fn(Option<&serde_json::Value>) -> bool,
) -> Option<serde_json::Value> {
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    loop {
        let remain = deadline
            .checked_duration_since(std::time::Instant::now())
            .expect("timed out waiting for status item update");
        let item = rx.recv_timeout(remain).expect("status item channel open");
        if pred(item.as_ref()) {
            return item;
        }
    }
}

fn create_fixture(path: &Path, password: &str, key: Option<&[u8]>, minor: u16) {
    let mut db = Database::new();
    db.config.version = DatabaseVersion::KDB4(minor);
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut credentials = DatabaseKey::new().with_password(password);
    if let Some(mut key) = key {
        credentials = credentials.with_keyfile(&mut key).unwrap();
    }
    db.save(&mut File::create_new(path).unwrap(), credentials)
        .unwrap();
}

fn submit(kind: AccessIntentKind, id: Option<&str>, secret: Option<&str>) {
    submit_access_at(
        AccessIntent {
            kind,
            id: id.map(Into::into),
            secret: secret.map(Into::into),
        },
        0,
    )
    .unwrap();
}

#[test]
fn reauthorize_preserves_file_identity_and_removal_requires_reopening_the_vault() {
    use AccessIntentKind as I;
    let temp = tempfile::tempdir().unwrap();
    let vault = temp.path().join("work.kdbx");
    let backup = temp.path().join("backup");
    fs::create_dir(&backup).unwrap();
    let other = backup.join("work.kdbx");
    let keyfile = temp.path().join("work.keyx");
    let password = temp.path().file_name().unwrap().to_str().unwrap();
    let key = [0x74; 32];
    fs::write(&keyfile, key).unwrap();
    create_fixture(&vault, password, Some(&key), 0);
    create_fixture(&other, password, None, 1);

    let (status_tx, status_rx) = mpsc::channel();
    let (close_prompt_tx, close_prompt_rx) = mpsc::channel();
    let _ = MOCK_HOST.set(Mutex::new(MockHostState {
        pick: None,
        omit_display_name: false,
        refs: HashMap::new(),
        sequence: 0,
        deny_next_access: false,
        status_tx,
        close_prompt_tx,
    }));

    let vtable = KeevaPlatformVTable {
        abi_version: KEEVA_HOST_ABI_VERSION,
        user_data: ptr::null_mut(),
        pick_open_file: Some(cb_pick_open_file),
        pick_save_file: None,
        application_support_directory: None,
        create_reference: None,
        read_file: Some(cb_read_file),
        atomic_replace: None,
        write_new_file: None,
        keychain_put: None,
        keychain_get: None,
        keychain_delete: None,
        keychain_list: Some(cb_keychain_list),
        biometric_capability: Some(cb_biometric_capability),
        clipboard_write: None,
        clipboard_clear_if_token: None,
        clipboard_read_image: None,
        capture_screen_image: None,
        pick_photo_image: None,
        capture_camera_image: None,
        open_url: None,
        open_web_auth: None,
        release_reference: Some(cb_release_reference),
        discard_handle: None,
        discard_save_grant: None,
        reveal_in_file_manager: None,
        set_status_item: Some(cb_set_status_item),
        activate_window: None,
        hide_window: None,
        open_settings_window: None,
        close_secondary_windows: None,
        request_application_termination: None,
        prompt_window_close: Some(cb_prompt_window_close),
        hide_secondary_window: Some(cb_noop_str),
        restore_secondary_windows: Some(cb_noop_str),
        complete_termination: Some(cb_noop_str),
    };
    let support_dir = CString::new(temp.path().join("settings").to_str().unwrap()).unwrap();
    let locale = CString::new("en-US").unwrap();
    assert!(unsafe { keeva_host_init(&vtable, support_dir.as_ptr(), locale.as_ptr()) });

    assert_eq!(access_view().phase, AccessPhase::Welcome);
    mock_state().lock().unwrap().pick = Some(vault.clone());
    submit(I::OpenFile, None, None);
    let row = access_view().target.unwrap();
    assert_eq!(row.kdbx_minor, Some(0));
    let id = Some(row.id.as_str());
    submit(I::OpenFile, None, None); // Picker cancellation.
    assert_eq!(access_view().target.unwrap().id, row.id);
    mock_state().lock().unwrap().deny_next_access = true;
    submit(I::UnlockWithPassword, id, Some(password));
    let denied_view = access_view();
    assert!(
        denied_view
            .actions
            .iter()
            .any(|a| a.kind == I::Reauthorize && a.enabled && a.id.as_deref() == id)
    );
    assert_eq!(
        denied_view.recovery,
        Some(AccessRecoveryView {
            reason: UnavailableReasonView::PermissionDenied,
            actions: vec![RecoveryActionView {
                kind: RecoveryActionKindView::PickOriginalFile,
                id: Some(row.id.clone()),
                enabled: true,
                is_primary: true,
            }],
        })
    );
    mock_state().lock().unwrap().pick = Some(other.clone());
    submit(I::Reauthorize, id, None);
    assert_eq!(
        access_view().issue.unwrap().kind,
        AccessIssueKind::DifferentFile
    );
    assert_eq!(access_view().recent.len(), 1);
    mock_state().lock().unwrap().pick = Some(vault.clone());
    submit(I::Reauthorize, id, None);
    assert_eq!(access_view().target.unwrap().id, row.id);
    assert!(access_view().target.unwrap().unavailable_reason.is_none());
    submit(I::UnlockWithPassword, id, Some(password));
    assert_eq!(access_view().phase, AccessPhase::Locked);
    mock_state().lock().unwrap().pick = Some(keyfile.clone());
    submit(I::ChooseKeyFile, id, None);
    submit(I::ForgetRecent, id, None);
    assert!(access_view().recent.is_empty());
    assert_eq!(access_view().phase, AccessPhase::Welcome);
    assert!(mock_state().lock().unwrap().refs.is_empty());
    submit(I::UnlockWithPassword, id, Some(password));
    assert_eq!(access_view().phase, AccessPhase::Welcome);
    mock_state().lock().unwrap().pick = Some(vault);
    submit(I::OpenFile, None, None);
    let reopened = access_view().target.unwrap();
    assert!(reopened.key_file_name.is_none());
    mock_state().lock().unwrap().pick = Some(keyfile);
    submit(I::ChooseKeyFile, Some(&reopened.id), None);
    submit(I::UnlockWithPassword, Some(&reopened.id), Some(password));
    assert_eq!(access_view().phase, AccessPhase::Unlocked);

    let workspace = workspace_start(None).unwrap();
    assert!(workspace.write_restriction.is_none());
    let menu = menu_snapshot(MenuContextView {
        window: "main".into(),
        modal: false,
        busy: false,
        unsubmitted: false,
        in_recycle: false,
        session: Some(workspace.session.clone()),
        entry: None,
        group: None,
        focus: None,
        text_actions: Vec::new(),
    });
    assert!(
        menu.items
            .iter()
            .find(|item| item.action == MenuItemActionView::Lock)
            .unwrap()
            .visible
    );
    let expected_primary = menu
        .items
        .iter()
        .find(|item| item.action == MenuItemActionView::OpenMain)
        .unwrap()
        .reference
        .as_str();
    let status_item = wait_for_status(&status_rx, |item| {
        item.and_then(|v| v["header"].as_str()) == Some("work.kdbx · Unlocked")
            && item.and_then(|v| v["primaryReference"].as_str()) == Some(expected_primary)
    })
    .unwrap();
    assert_eq!(
        status_item["primaryReference"].as_str(),
        Some(expected_primary)
    );
    for action in status_item["actions"].as_array().unwrap() {
        assert_eq!(
            action["separatorBefore"].as_bool(),
            Some(action["id"].as_str() == Some("appSettings"))
        );
    }

    assert!(
        workspace_begin_draft(
            workspace.session.clone(),
            Some("s/e".into()),
            Some("g".into()),
        )
        .is_err()
    );
    let draft = workspace_begin_draft(workspace.session.clone(), None, None)
        .unwrap_or_else(|err| panic!("begin_draft failed: {:?}", err.kind));
    assert!(draft.supports_totp);
    assert!(draft.entry_id.is_none());
    assert!(draft.fields.iter().any(|field| field.is_secret
        && field.template_field_kind == Some(TemplateFieldKindView::Password)));
    workspace_discard_draft(workspace.session, draft.revision)
        .unwrap_or_else(|err| panic!("discard_draft failed: {:?}", err.kind));

    let sec_ids = CString::new(r#"["gen"]"#).unwrap();
    unsafe { keeva_host_begin_close_coordination(1, sec_ids.as_ptr()) };
    let (req_id, win_id, _) = close_prompt_rx
        .recv_timeout(Duration::from_secs(5))
        .expect("close prompt for secondary window");
    assert_eq!(win_id, "gen");
    let req_c = CString::new(req_id).unwrap();
    unsafe { keeva_host_report_window_close_result(req_c.as_ptr(), false) };

    assert_eq!(access_view().recent.len(), 1);
    assert_eq!(access_view().recent[0].id, reopened.id);
    lock();
    mock_state().lock().unwrap().pick = Some(other);
    submit(I::OpenFile, None, None);
    let other = access_view().target.unwrap();
    assert_ne!(other.id, row.id);
    assert_eq!(other.kdbx_minor, Some(1));

    // Also verify the facade flow when OS omits display_name across open, unlock, and status projection.
    lock();
    let missing_vault = temp.path().join("opaque.kdbx");
    create_fixture(&missing_vault, "synthetic-pw", None, 1);
    mock_state().lock().unwrap().omit_display_name = true;
    mock_state().lock().unwrap().pick = Some(missing_vault);
    submit(I::OpenFile, None, None);
    let missing_row = access_view().target.unwrap();
    assert_eq!(missing_row.file_name, None);
    submit(
        I::UnlockWithPassword,
        Some(&missing_row.id),
        Some("synthetic-pw"),
    );
    assert_eq!(access_view().phase, AccessPhase::Unlocked);
    wait_for_status(&status_rx, |item| {
        item.and_then(|v| v["header"].as_str()) == Some("Untitled Vault · Unlocked")
    });

    keeva_host_shutdown();
    wait_for_status(&status_rx, |item| item.is_none());
}
