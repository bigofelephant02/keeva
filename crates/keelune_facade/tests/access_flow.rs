//! Exercise the same facade that the generated Dart calls. Only the file picker,
//! leases and device capability are substituted. Reads use real owned descriptors.
#![cfg(unix)]
use keelune_facade::api::{access::*, session::*, workspace::*, workspace_draft::*};
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
};
use std::{
    collections::{HashMap, VecDeque},
    fs::{self, File},
    os::{fd::IntoRawFd, unix::fs::MetadataExt},
    path::{Path, PathBuf},
};

#[derive(Default)]
struct Host {
    pick: Option<PathBuf>,
    refs: HashMap<String, PathBuf>,
    leases: HashMap<String, PathBuf>,
    sequence: usize,
    deny_next_access: bool,
}

impl Host {
    fn issue(&mut self) -> String {
        self.sequence += 1;
        self.sequence.to_string()
    }

    fn drive(&mut self, reply: ReplyView) {
        let mut effects: VecDeque<_> = reply.effects.into();
        while let Some(effect) = effects.pop_front() {
            let mut result = OutcomeView {
                kind: OutcomeKind::AccessFailed,
                token: effect.token,
                bytes: vec![],
                error: None,
                owner: None,
                keychain_error: None,
                accounts: vec![],
                selection: None,
                lease: None,
                fd: None,
                identity_scope: None,
                identity_value: None,
                biometric: None,
                account: None,
            };
            match effect.kind.expect("typed host request") {
                EffectKind::KeychainList => result.kind = OutcomeKind::KeychainListed,
                EffectKind::BiometricCapability => {
                    result.kind = OutcomeKind::BiometricCapability;
                    result.biometric = Some(BiometricMethod::TouchId);
                }
                EffectKind::PickOpenFile => {
                    result.kind = OutcomeKind::FileSelected;
                    if let Some(path) = self.pick.take() {
                        let reference = self.issue();
                        let name = path.file_name().unwrap().to_str().unwrap();
                        result.selection = Some(FileSelectionView {
                            reference: reference.clone(),
                            file_name: name.into(),
                            directory: None,
                            writable: Some(true),
                        });
                        self.refs.insert(reference, path);
                    }
                }
                EffectKind::BeginAccess => {
                    if std::mem::take(&mut self.deny_next_access) {
                        result.error = Some(FileErrorView::PermissionDenied);
                    } else {
                        let lease = self.issue();
                        self.leases
                            .insert(lease.clone(), self.refs[&effect.reference].clone());
                        result.kind = OutcomeKind::AccessLease;
                        result.lease = Some(lease);
                    }
                }
                EffectKind::OpenFile => {
                    let f = File::open(&self.leases[&effect.reference]).unwrap();
                    let metadata = f.metadata().unwrap();
                    result.kind = OutcomeKind::FileOpened;
                    result.identity_scope = Some(metadata.dev().to_string());
                    result.identity_value = Some(metadata.ino().to_string());
                    result.fd = Some(f.into_raw_fd());
                }
                EffectKind::EndAccess => {
                    assert!(
                        self.leases.remove(&effect.reference).is_some(),
                        "a lease must be returned once"
                    );
                    continue;
                }
                EffectKind::ReleaseReference => {
                    assert!(
                        self.refs.remove(&effect.reference).is_some(),
                        "a reference must be released once"
                    );
                    continue;
                }
                EffectKind::WakeAt => continue,
                other => panic!("unexpected system operation {other:?}"),
            }
            effects.extend(report_effect(result, 100).effects);
        }
        assert!(
            self.leases.is_empty(),
            "no leases outlive the user operation"
        );
    }

    fn submit(&mut self, kind: AccessIntentKind, id: Option<&str>, secret: Option<&str>) {
        self.drive(
            submit_access(AccessIntent {
                kind,
                id: id.map(Into::into),
                secret: secret.map(Into::into),
            })
            .unwrap(),
        );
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

#[test]
fn reauthorize_preserves_file_identity_and_compound_unlock_survives_history_removal() {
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
    let mut host = Host::default();
    host.drive(start_access(
        temp.path().join("settings").to_str().unwrap().into(),
    ));
    assert_eq!(access_view().phase, AccessPhase::Welcome);
    host.pick = Some(vault.clone());
    host.submit(I::OpenFile, None, None);
    let row = access_view().target.unwrap();
    assert_eq!(row.kdbx_minor, Some(0));
    let id = Some(row.id.as_str());
    host.submit(I::OpenFile, None, None); // Picker cancellation.
    assert_eq!(access_view().target.unwrap().id, row.id);
    host.deny_next_access = true;
    host.submit(I::UnlockWithPassword, id, Some(password));
    assert!(
        access_view()
            .actions
            .iter()
            .any(|a| a.kind == I::Reauthorize && a.enabled && a.id.as_deref() == id)
    );
    host.pick = Some(other.clone());
    host.submit(I::Reauthorize, id, None);
    assert_eq!(
        access_view().issue.unwrap().kind,
        AccessIssueKind::DifferentFile
    );
    assert_eq!(access_view().recent.len(), 1);
    host.pick = Some(vault);
    host.submit(I::Reauthorize, id, None);
    assert_eq!(access_view().target.unwrap().id, row.id);
    assert!(access_view().target.unwrap().unavailable_reason.is_none());
    host.submit(I::UnlockWithPassword, id, Some(password));
    assert_eq!(access_view().phase, AccessPhase::Locked);
    host.pick = Some(keyfile);
    host.submit(I::ChooseKeyFile, id, None);
    host.submit(I::ForgetRecent, id, None);
    assert!(access_view().recent.is_empty());
    host.submit(I::UnlockWithPassword, id, Some(password));
    assert_eq!(access_view().phase, AccessPhase::Unlocked);
    let workspace = workspace_start(None).unwrap();
    assert!(workspace.write_restriction.is_some());
    assert_eq!(
        workspace_begin_draft(workspace.session, None, None)
            .err()
            .map(|issue| issue.kind),
        Some(DraftIssueKindView::Unavailable)
    );
    assert!(
        access_view().recent.is_empty(),
        "unlock must not reinsert a removed record"
    );
    host.drive(lock());
    host.pick = Some(other);
    host.submit(I::OpenFile, None, None);
    let other = access_view().target.unwrap();
    assert_ne!(other.id, row.id);
    assert_eq!(other.kdbx_minor, Some(1));
    host.drive(shutdown());
}
