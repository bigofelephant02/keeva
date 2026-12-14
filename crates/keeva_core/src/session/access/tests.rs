use super::*;
use crate::UnavailableReason;
use crate::remote::cache::CacheMetadata;
use crate::session::tests::{PASSWORD, fixture};

fn remote_vault(id: &str, source: VaultSource, reason: Option<UnavailableReason>) -> RecentVault {
    RecentVault {
        id: id.into(),
        identity: Some(FileIdentity {
            scope: "test".into(),
            value: id.into(),
        }),
        key_file: None,
        source,
        remote_version: None,
        display_name: Some(id.into()),
        file_name: Some(format!("{id}.kdbx")),
        directory: "/".into(),
        kdbx_minor: Some(1),
        kdf: Some(crate::KdfKind::AesKdf),
        unavailable_reason: reason,
        last_opened_ms: Some(1),
        read_only: false,
        quick_unlock: None,
    }
}

#[test]
fn access_view_recovery_projects_ordered_actions_without_ui_branching() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    // 1. Local + PermissionDenied -> ONLY PickOriginalFile (no ChooseAnother).
    let local = remote_vault(
        "local-1",
        VaultSource::Local {
            reference: "ref-1".into(),
        },
        Some(UnavailableReason::PermissionDenied),
    );
    core.with(|s| s.access.target = Some(local));
    assert_eq!(
        core.access_view().recovery,
        Some(AccessRecovery {
            reason: UnavailableReason::PermissionDenied,
            actions: vec![RecoveryAction {
                kind: RecoveryActionKind::PickOriginalFile,
                id: Some("local-1".into()),
                enabled: true,
                is_primary: true,
            }],
        })
    );

    // 2. WebDAV + AuthExpired without cache -> [ReauthorizeWebDav, ChooseAnother].
    let dav_src = VaultSource::WebDav {
        connection_id: "dav-1".into(),
        remote_path: "/a.kdbx".into(),
    };
    let dav = remote_vault(
        "dav-v",
        dav_src.clone(),
        Some(UnavailableReason::AuthExpired),
    );
    core.with(|s| s.access.target = Some(dav));
    assert_eq!(
        core.access_view().recovery,
        Some(AccessRecovery {
            reason: UnavailableReason::AuthExpired,
            actions: vec![
                RecoveryAction {
                    kind: RecoveryActionKind::ReauthorizeWebDav {
                        connection_id: "dav-1".into(),
                    },
                    id: Some("dav-v".into()),
                    enabled: true,
                    is_primary: true,
                },
                RecoveryAction {
                    kind: RecoveryActionKind::ChooseAnother,
                    id: None,
                    enabled: true,
                    is_primary: false,
                },
            ],
        })
    );

    // 3. WebDAV + AuthExpired WITH valid cache -> inserts OpenOfflineCache between primary and ChooseAnother.
    core.local_data
        .get()
        .unwrap()
        .cache
        .put(
            &CacheMetadata {
                vault_id: "dav-v".into(),
                source: dav_src,
                remote_version: None,
                updated_at_ms: 10,
            },
            &fixture(),
        )
        .unwrap();
    assert_eq!(
        core.access_view().recovery,
        Some(AccessRecovery {
            reason: UnavailableReason::AuthExpired,
            actions: vec![
                RecoveryAction {
                    kind: RecoveryActionKind::ReauthorizeWebDav {
                        connection_id: "dav-1".into(),
                    },
                    id: Some("dav-v".into()),
                    enabled: true,
                    is_primary: true,
                },
                RecoveryAction {
                    kind: RecoveryActionKind::OpenOfflineCache,
                    id: Some("dav-v".into()),
                    enabled: true,
                    is_primary: false,
                },
                RecoveryAction {
                    kind: RecoveryActionKind::ChooseAnother,
                    id: None,
                    enabled: true,
                    is_primary: false,
                },
            ],
        })
    );

    // 4. NetworkUnavailable with cache -> [Retry (primary), OpenOfflineCache, ChooseAnother].
    core.with(|s| {
        s.access.target.as_mut().unwrap().unavailable_reason =
            Some(UnavailableReason::NetworkUnavailable);
    });
    assert_eq!(
        core.access_view().recovery,
        Some(AccessRecovery {
            reason: UnavailableReason::NetworkUnavailable,
            actions: vec![
                RecoveryAction {
                    kind: RecoveryActionKind::Retry,
                    id: Some("dav-v".into()),
                    enabled: true,
                    is_primary: true,
                },
                RecoveryAction {
                    kind: RecoveryActionKind::OpenOfflineCache,
                    id: Some("dav-v".into()),
                    enabled: true,
                    is_primary: false,
                },
                RecoveryAction {
                    kind: RecoveryActionKind::ChooseAnother,
                    id: None,
                    enabled: true,
                    is_primary: false,
                },
            ],
        })
    );

    // 5. Dropbox + AuthExpired (when Dropbox enabled) -> [ReauthorizeDropbox, ChooseAnother].
    let dropbox = remote_vault(
        "dbx-v",
        VaultSource::Dropbox {
            connection_id: "dbx-1".into(),
            file_id: "id:1".into(),
            path_display: "/b.kdbx".into(),
        },
        Some(UnavailableReason::AuthExpired),
    );
    core.with(|s| {
        s.connections.dropbox_app_key = Some("syn-app-key".into());
        s.access.target = Some(dropbox);
    });
    assert_eq!(
        core.access_view().recovery,
        Some(AccessRecovery {
            reason: UnavailableReason::AuthExpired,
            actions: vec![
                RecoveryAction {
                    kind: RecoveryActionKind::ReauthorizeDropbox,
                    id: Some("dbx-v".into()),
                    enabled: true,
                    is_primary: true,
                },
                RecoveryAction {
                    kind: RecoveryActionKind::ChooseAnother,
                    id: None,
                    enabled: true,
                    is_primary: false,
                },
            ],
        })
    );

    // 6. Local + NotFound while checking/stopped disables buttons and omits OpenOfflineCache.
    let missing = remote_vault(
        "local-missing",
        VaultSource::Local {
            reference: "ref-2".into(),
        },
        Some(UnavailableReason::NotFound),
    );
    core.with(|s| {
        s.access.target = Some(missing);
        s.access.stopped = true;
    });
    assert_eq!(
        core.access_view().recovery,
        Some(AccessRecovery {
            reason: UnavailableReason::NotFound,
            actions: vec![
                RecoveryAction {
                    kind: RecoveryActionKind::Retry,
                    id: Some("local-missing".into()),
                    enabled: false,
                    is_primary: true,
                },
                RecoveryAction {
                    kind: RecoveryActionKind::ChooseAnother,
                    id: None,
                    enabled: false,
                    is_primary: false,
                },
            ],
        })
    );

    // 7. Available target -> recovery is None.
    core.with(|s| {
        s.access.stopped = false;
        s.access.target.as_mut().unwrap().unavailable_reason = None;
    });
    assert_eq!(core.access_view().recovery, None);

    // 8. Quick unlock KeychainGet passes interactive: true (not a hardcoded locale prompt).
    let qv = RecentVault {
        quick_unlock: Some(QuickUnlock {
            requires_password: false,
            account: "qk-acct".into(),
            version: 1,
        }),
        ..remote_vault(
            "local-quick",
            VaultSource::Local {
                reference: "ref-q".into(),
            },
            None,
        )
    };
    let dir2 = tempfile::tempdir().unwrap();
    let core2 = Core::new();
    core2.start(dir2.path().to_owned());
    core2
        .recent()
        .unwrap()
        .store_entry(qv.clone(), true)
        .unwrap();
    core2.with(|s| {
        s.access.biometric = Some(BiometricMethod::TouchId);
        s.access.target = Some(qv);
    });
    let reply = core2.submit_access_at(AccessIntent::QuickUnlock("local-quick".into()), 0);
    assert!(matches!(
        reply.effects.as_slice(),
        [Effect::KeychainGet {
            interactive: true,
            ..
        }]
    ));
    let _ = PASSWORD;
}
