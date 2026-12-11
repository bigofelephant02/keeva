use super::*;
use crate::UnavailableReason;
use crate::connections::{ConnectionKind, ConnectionRecord};
use crate::remote::VaultSource;

#[test]
fn remote_error_mapping_and_dropbox_disabled_projection() {
    assert_eq!(
        remote_error_for_unavailable(UnavailableReason::AuthExpired),
        RemoteError::AuthExpired
    );
    assert_eq!(
        remote_error_for_unavailable(UnavailableReason::NetworkUnavailable),
        RemoteError::NetworkUnavailable
    );
    assert_eq!(
        remote_error_for_unavailable(UnavailableReason::NotFound),
        RemoteError::NotFound
    );
    assert_eq!(
        remote_error_for_unavailable(UnavailableReason::PermissionDenied),
        RemoteError::InvalidResponse
    );
    assert_eq!(
        remote_error_for_unavailable(UnavailableReason::Unreadable),
        RemoteError::InvalidResponse
    );

    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    core.with(|s| s.connections.dropbox_app_key = None);
    assert_eq!(
        core.begin_dropbox_connect().err(),
        Some(RemoteSubmitError::DropboxDisabled)
    );
}

#[test]
fn queue_remote_emits_noninteractive_keychain_get() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    let local = core.local_data.get().unwrap();
    local
        .connections
        .upsert(ConnectionRecord {
            connection_id: "conn-kget".into(),
            kind: ConnectionKind::WebDav,
            display_name: "Test".into(),
            webdav_base_url: Some("https://dav.example.com".into()),
            dropbox_account_id: None,
            keychain_account: "remote-connection-v1:conn-kget".into(),
        })
        .unwrap();
    let reply = core.browse_remote_folder("conn-kget", "/").unwrap();
    assert!(reply.effects.iter().any(|effect| matches!(
        effect,
        Effect::KeychainGet { account, interactive: false, .. } if account == "remote-connection-v1:conn-kget"
    )));
}

#[test]
fn resolve_remote_submit_projects_navigation_and_errors_across_flows() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    // 1. AddWebDav succeeds -> navigate to Browser and clear credentials.
    let added = core.resolve_remote_submit(
        &RemoteSubmitKind::AddWebDav,
        &[
            Event::ConnectionsChanged,
            Event::ConnectionAdded {
                id: "conn-1".into(),
            },
        ],
    );
    assert_eq!(
        added,
        RemoteSubmitOutcome {
            navigation: RemoteSubmitNavigation::Browser {
                connection_id: "conn-1".into(),
                browse_folder: "/".into(),
            },
            error: None,
            clear_credentials: true,
            connections_changed: true,
            needs_access_refresh: false,
            cancelled: false,
        }
    );

    // 2. ConnectDropbox cancelled -> no error, navigation unchanged, cancelled=true.
    let cancelled = core.resolve_remote_submit(
        &RemoteSubmitKind::ConnectDropbox,
        &[Event::DropboxAuthCancelled],
    );
    assert_eq!(
        cancelled,
        RemoteSubmitOutcome {
            navigation: RemoteSubmitNavigation::Unchanged,
            error: None,
            clear_credentials: false,
            connections_changed: false,
            needs_access_refresh: false,
            cancelled: true,
        }
    );

    // 3. ReauthorizeWebDav modal succeeded -> Close and clear credentials.
    let reauth_ok = core.resolve_remote_submit(
        &RemoteSubmitKind::ReauthorizeWebDav {
            connection_id: "conn-1".into(),
            from_browser: false,
            browse_folder: "/".into(),
            modal_reauthorize: true,
        },
        &[
            Event::ConnectionUpdated {
                id: "conn-1".into(),
            },
            Event::RemoteReauthorized {
                id: "conn-1".into(),
            },
        ],
    );
    assert_eq!(
        reauth_ok,
        RemoteSubmitOutcome {
            navigation: RemoteSubmitNavigation::Close,
            error: None,
            clear_credentials: true,
            connections_changed: true,
            needs_access_refresh: false,
            cancelled: false,
        }
    );

    // 4. ReauthorizeWebDav when target stays NetworkUnavailable -> maps UnavailableReason to RemoteError.
    core.with(|s| {
        s.access.target = Some(RecentVault {
            id: "v1".into(),
            identity: None,
            key_file: None,
            source: VaultSource::WebDav {
                connection_id: "conn-1".into(),
                remote_path: "/v.kdbx".into(),
            },
            remote_version: None,
            display_name: None,
            file_name: Some("v.kdbx".into()),
            directory: "/".into(),
            kdbx_minor: None,
            kdf: None,
            unavailable_reason: Some(UnavailableReason::NetworkUnavailable),
            last_opened_ms: None,
            read_only: false,
            quick_unlock: None,
        });
    });
    let reauth_net_fail = core.resolve_remote_submit(
        &RemoteSubmitKind::ReauthorizeWebDav {
            connection_id: "conn-1".into(),
            from_browser: false,
            browse_folder: "/".into(),
            modal_reauthorize: true,
        },
        &[Event::ConnectionUpdated {
            id: "conn-1".into(),
        }],
    );
    assert_eq!(
        reauth_net_fail,
        RemoteSubmitOutcome {
            navigation: RemoteSubmitNavigation::Unchanged,
            error: Some(RemoteSubmitError::Remote(RemoteError::NetworkUnavailable)),
            clear_credentials: true,
            connections_changed: true,
            needs_access_refresh: true,
            cancelled: false,
        }
    );

    // 5. OpenVault reports RemoteVaultOpened -> Close; RecoverAccess clears error -> Close.
    let opened = core.resolve_remote_submit(
        &RemoteSubmitKind::OpenVault,
        &[Event::RemoteVaultOpened { id: "v1".into() }],
    );
    assert_eq!(opened.navigation, RemoteSubmitNavigation::Close);
    assert!(opened.error.is_none());

    let recover_fail = core.resolve_remote_submit(
        &RemoteSubmitKind::RecoverAccess {
            action: AccessActionKind::Retry,
        },
        &[],
    );
    assert_eq!(
        recover_fail.error,
        Some(RemoteSubmitError::Remote(RemoteError::NetworkUnavailable))
    );

    core.with(|s| {
        s.access.target.as_mut().unwrap().unavailable_reason = None;
    });
    let recover_cache = core.resolve_remote_submit(
        &RemoteSubmitKind::RecoverAccess {
            action: AccessActionKind::OpenOfflineCache,
        },
        &[],
    );
    assert_eq!(recover_cache.navigation, RemoteSubmitNavigation::Close);
    assert!(recover_cache.error.is_none());
}
