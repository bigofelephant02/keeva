//! Exercise the same facade that the generated Dart calls. Only the file picker,
//! device capability are substituted. The host reads bounded bytes.
#![cfg(unix)]
use keelune_facade::api::{access::*, session::*, workspace::*, workspace_draft::*};
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
};
use std::{
    collections::{HashMap, VecDeque},
    fs::{self, File},
    io::Read,
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
};

#[derive(Default)]
struct Host {
    pick: Option<PathBuf>,
    refs: HashMap<String, PathBuf>,
    sequence: usize,
    deny_next_access: bool,
    status_item_removals: usize,
}

impl Host {
    fn issue(&mut self) -> String {
        self.sequence += 1;
        self.sequence.to_string()
    }

    fn drive(&mut self, reply: ReplyView) {
        let mut effects: VecDeque<_> = reply.effects.into();
        while let Some(effect) = effects.pop_front() {
            let result = match effect {
                EffectView::KeychainList { token } => OutcomeInput::KeychainListed {
                    token,
                    accounts: Some(Vec::new()),
                    error: None,
                    system_error: None,
                },
                EffectView::BiometricCapability { token } => OutcomeInput::BiometricCapability {
                    token,
                    method: Some(BiometricMethod::TouchId),
                },
                EffectView::PickOpenFile { token, .. } => {
                    let file = self.pick.take().map(|path| {
                        let reference = self.issue();
                        let display_name = path.file_name().unwrap().to_str().unwrap().to_owned();
                        self.refs.insert(reference.clone(), path);
                        FileSelectionView {
                            reference,
                            display_name,
                            directory: None,
                            writable: Some(true),
                        }
                    });
                    OutcomeInput::OpenFilePicked {
                        token,
                        file,
                        error: None,
                        system_error: None,
                    }
                }
                EffectView::ReadFile {
                    token,
                    reference,
                    max_bytes,
                } => {
                    let (read, error) = if std::mem::take(&mut self.deny_next_access) {
                        (None, Some(FileErrorView::PermissionDenied))
                    } else {
                        let file = File::open(&self.refs[&reference]).unwrap();
                        let metadata = file.metadata().unwrap();
                        let mut bytes = Vec::new();
                        file.take(max_bytes + 1).read_to_end(&mut bytes).unwrap();
                        if bytes.len() as u64 > max_bytes {
                            (None, Some(FileErrorView::TooLarge))
                        } else {
                            (
                                Some(FileReadView {
                                    bytes,
                                    identity: Some(FileIdentityView {
                                        scope: metadata.dev().to_string(),
                                        value: metadata.ino().to_string(),
                                    }),
                                    writable: Some(true),
                                }),
                                None,
                            )
                        }
                    };
                    OutcomeInput::FileRead {
                        token,
                        read,
                        error,
                        system_error: None,
                    }
                }
                EffectView::ReleaseReference { reference } => {
                    assert!(
                        self.refs.remove(&reference).is_some(),
                        "a reference must be released once"
                    );
                    continue;
                }
                EffectView::SetStatusItem { item: None } => {
                    self.status_item_removals += 1;
                    continue;
                }
                EffectView::WakeAt { .. } => continue,
                _ => panic!("unexpected system operation"),
            };
            effects.extend(report_effect(result, 100).effects);
        }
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
    assert!(workspace.write_restriction.is_none());
    assert!(workspace_begin_draft(workspace.session, None, None).is_ok());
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
    assert_eq!(host.status_item_removals, 0);
    host.drive(shutdown());
    assert_eq!(host.status_item_removals, 1);
}
