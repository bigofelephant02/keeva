//! 会话接口：解锁、锁定、平台结果回传、用户活动、状态。
//! 只暴露 facade 自有的视图类型；core 与 keepass 类型不出现在签名中。

use std::sync::OnceLock;

use keelune_core::{Core, Zeroizing};

pub use super::close::*;
pub use super::session_views::*;

pub(crate) fn core() -> &'static Core {
    static CORE: OnceLock<Core> = OnceLock::new();
    CORE.get_or_init(Core::new)
}

/// Runs on the default bridge worker, as local creation does.
/// Validate vault creation inputs in Core before starting KDBX encoding or pickers.
pub fn create_vault_validated(
    name: String,
    master: String,
    confirmation: String,
    generate_key_file: bool,
    destination: CreateDestinationView,
) -> Result<ReplyView, CreateValidationErrorView> {
    let master = Zeroizing::new(master);
    let confirmation = Zeroizing::new(confirmation);
    core()
        .create_vault_validated(
            &name,
            &master,
            &confirmation,
            generate_key_file,
            destination.into(),
        )
        .map(Into::into)
        .map_err(Into::into)
}

/// Execute an opaque shared Rust HTTP task without exposing its request to Flutter.
pub fn run_http_task(token: u64, now_ms: u64) -> ReplyView {
    core()
        .run_http_task(token, crate::http::transport(), now_ms)
        .into()
}

pub fn report_effect(outcome: OutcomeInput, now_ms: u64) -> ReplyView {
    core().report(outcome.into(), now_ms).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_effect(token: u64) -> bool {
    core().claim_effect(token)
}

#[flutter_rust_bridge::frb(sync)]
pub fn lock() -> ReplyView {
    core().lock().into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn report_activity(now_ms: u64) -> ReplyView {
    core().activity(now_ms).into()
}

/// 宿主原样转交系统事件；是否锁定由 Rust 判定。
#[flutter_rust_bridge::frb(sync)]
pub fn report_system_event(event: SystemEventView) -> ReplyView {
    core().system_event(event.into()).into()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::remote::RemoteErrorView;
    use keelune_core::{
        ClipboardClearResult, CloseScope, CreateValidationError, Effect, Event, FileError,
        ImageReadError, Outcome, Reply, SystemErrorDetail, SystemErrorDomain, WebAuthError,
        close::{CloseReply, Decision},
    };

    #[test]
    fn create_destination_maps_local_and_remote_without_changing_metadata() {
        let local: keelune_core::CreateDestination = CreateDestinationView::Local.into();
        assert!(local == keelune_core::CreateDestination::Local);
        let remote: keelune_core::CreateDestination = CreateDestinationView::Remote {
            connection_id: "synthetic-connection".into(),
            folder_path: "/Synthetic Folder/".into(),
        }
        .into();
        assert!(
            remote
                == keelune_core::CreateDestination::Remote {
                    connection_id: "synthetic-connection".into(),
                    folder_path: "/Synthetic Folder/".into(),
                },
            "the facade must not normalize or reinterpret the destination"
        );
    }

    #[test]
    fn create_validation_errors_and_validated_command_delegate_to_core() {
        for (core_error, expected) in [
            (
                CreateValidationError::EmptyName,
                CreateValidationErrorView::EmptyName,
            ),
            (
                CreateValidationError::EmptyPassword,
                CreateValidationErrorView::EmptyPassword,
            ),
            (
                CreateValidationError::PasswordTooLong,
                CreateValidationErrorView::PasswordTooLong,
            ),
            (
                CreateValidationError::PasswordConfirmationMismatch,
                CreateValidationErrorView::PasswordConfirmationMismatch,
            ),
        ] {
            assert_eq!(CreateValidationErrorView::from(core_error), expected);
        }
        let empty_name = create_vault_validated(
            "   ".into(),
            "synthetic-pw".into(),
            "synthetic-pw".into(),
            false,
            CreateDestinationView::Local,
        );
        assert!(matches!(
            empty_name,
            Err(CreateValidationErrorView::EmptyName)
        ));
        let mismatch = create_vault_validated(
            "Synthetic".into(),
            "synthetic-pw-a".into(),
            "synthetic-pw-b".into(),
            false,
            CreateDestinationView::Local,
        );
        assert!(matches!(
            mismatch,
            Err(CreateValidationErrorView::PasswordConfirmationMismatch)
        ));
    }

    #[test]
    fn close_scope_and_decision_map_without_business_rules() {
        assert_eq!(CloseScope::from(CloseScopeView::Window), CloseScope::Window);
        assert_eq!(
            CloseScope::from(CloseScopeView::Process),
            CloseScope::Process
        );
        assert_eq!(
            CloseScope::from(CloseScopeView::SecondaryWindow),
            CloseScope::SecondaryWindow
        );
        assert!(Decision::from(CloseDecisionView::ContinueEditing) == Decision::Continue);
        assert!(Decision::from(CloseDecisionView::Discard) == Decision::Discard);
        assert!(Decision::from(CloseDecisionView::Save) == Decision::Save);
        assert!(matches!(
            CloseReplyView::from(CloseReply::Confirm { can_save: true }),
            CloseReplyView::Confirm { can_save: true }
        ));
    }

    #[test]
    fn remote_events_preserve_core_failures_and_authorization_cancellation() {
        let view = ReplyView::from(Reply {
            effects: Vec::new(),
            http_tasks: Vec::new(),
            events: vec![
                Event::ConnectionsChanged,
                Event::ConnectionFailed(keelune_core::RemoteError::DropboxNotConfigured),
                Event::RemoteBrowseChanged,
                Event::RemoteBrowseFailed(keelune_core::RemoteError::NetworkUnavailable),
                Event::DropboxAuthCancelled,
            ],
        });
        assert!(view.changed);
        assert!(view.effects.is_empty());
        assert!(matches!(
            view.events.as_slice(),
            [
                EventView::ConnectionsChanged,
                EventView::ConnectionFailed {
                    error: RemoteErrorView::DropboxNotConfigured
                },
                EventView::RemoteBrowseChanged,
                EventView::RemoteBrowseFailed {
                    error: RemoteErrorView::NetworkUnavailable
                },
                EventView::DropboxAuthCancelled,
            ]
        ));

        let lifecycle = ReplyView::from(Reply {
            effects: Vec::new(),
            http_tasks: Vec::new(),
            events: vec![
                Event::ConnectionAdded {
                    id: "conn-1".into(),
                },
                Event::ConnectionUpdated {
                    id: "conn-2".into(),
                },
                Event::RemoteReauthorized {
                    id: "conn-3".into(),
                },
                Event::RemoteVaultOpened {
                    id: "vault-1".into(),
                },
            ],
        });
        assert!(lifecycle.changed);
        assert!(matches!(
            lifecycle.events.as_slice(),
            [
                EventView::ConnectionAdded { id: c1 },
                EventView::ConnectionUpdated { id: c2 },
                EventView::RemoteReauthorized { id: c3 },
                EventView::RemoteVaultOpened { id: v1 },
            ] if c1 == "conn-1" && c2 == "conn-2" && c3 == "conn-3" && v1 == "vault-1"
        ));

        let settled = ReplyView::from(Reply {
            effects: Vec::new(),
            http_tasks: Vec::new(),
            events: vec![Event::CloseSaveSettled {
                request_id: "close-req-1".into(),
            }],
        });
        assert!(settled.changed);
        assert!(matches!(
            settled.events.as_slice(),
            [EventView::CloseSaveSettled { request_id }] if request_id == "close-req-1"
        ));
    }

    #[test]
    fn file_error_unexpected_roundtrips_without_merging_into_io() {
        assert_eq!(
            FileError::from(FileErrorView::Unexpected),
            FileError::Unexpected
        );
        assert_eq!(
            FileErrorView::from(FileError::Unexpected),
            FileErrorView::Unexpected
        );
        let outcome: Outcome = OutcomeInput::FileRead {
            token: 42,
            read: None,
            error: Some(FileErrorView::Unexpected),
            system_error: None,
        }
        .into();
        assert_eq!(
            outcome,
            Outcome::FileRead {
                token: 42,
                result: Err(FileError::Unexpected),
            }
        );
    }

    #[test]
    fn save_grant_destination_identity_roundtrips_through_outcome_input() {
        let with_identity: Outcome = OutcomeInput::SaveFilePicked {
            token: 11,
            grant: Some(SaveGrantView {
                token: "synthetic-grant".into(),
                display_name: Some("vault.kdbx".into()),
                directory: Some("/synthetic".into()),
                destination_identity: Some(FileIdentityView {
                    scope: "synthetic-scope".into(),
                    value: "synthetic-id".into(),
                }),
            }),
            error: None,
            system_error: None,
        }
        .into();
        assert_eq!(
            with_identity,
            Outcome::SaveFilePicked {
                token: 11,
                result: Ok(Some(keelune_core::SaveGrant {
                    token: "synthetic-grant".into(),
                    display_name: Some("vault.kdbx".into()),
                    directory: Some("/synthetic".into()),
                    destination_identity: Some(keelune_core::FileIdentity {
                        scope: "synthetic-scope".into(),
                        value: "synthetic-id".into(),
                    }),
                })),
            }
        );

        let without_identity: Outcome = OutcomeInput::SaveFilePicked {
            token: 12,
            grant: Some(SaveGrantView {
                token: "synthetic-grant-2".into(),
                display_name: Some("vault2.kdbx".into()),
                directory: None,
                destination_identity: None,
            }),
            error: None,
            system_error: None,
        }
        .into();
        assert_eq!(
            without_identity,
            Outcome::SaveFilePicked {
                token: 12,
                result: Ok(Some(keelune_core::SaveGrant {
                    token: "synthetic-grant-2".into(),
                    display_name: Some("vault2.kdbx".into()),
                    directory: None,
                    destination_identity: None,
                })),
            }
        );
    }

    #[test]
    fn http_and_tls_system_errors_preserve_domain_and_numeric_code() {
        for (domain_view, domain, code) in [
            (SystemErrorDomainView::Http, SystemErrorDomain::Http, 503),
            (SystemErrorDomainView::Tls, SystemErrorDomain::Tls, -9807),
        ] {
            let outcome: Outcome = OutcomeInput::FileRead {
                token: u64::MAX,
                read: None,
                error: Some(FileErrorView::Io),
                system_error: Some(SystemErrorView {
                    domain: domain_view,
                    code,
                }),
            }
            .into();
            assert_eq!(
                outcome.system_error(),
                Some(SystemErrorDetail::new(domain, code))
            );
        }
    }

    #[test]
    fn web_auth_effect_view_preserves_atomic_parameters() {
        let effect = EffectView::from(Effect::OpenWebAuth {
            token: u64::MAX,
            auth_url: Zeroizing::new("https://example.test/authorize".to_owned()),
            callback_scheme: "keelune-test".to_owned(),
        });
        assert!(matches!(
            effect,
            EffectView::OpenWebAuth {
                token: u64::MAX,
                auth_url,
                callback_scheme,
            } if auth_url == "https://example.test/authorize"
                && callback_scheme == "keelune-test"
        ));
    }

    #[test]
    fn http_tasks_map_to_opaque_run_http_task_views() {
        for mutating in [false, true] {
            let view = ReplyView::from(Reply {
                effects: vec![Effect::WakeAt { at_ms: 42 }],
                http_tasks: vec![keelune_core::HttpTaskSpec {
                    token: u64::MAX,
                    mutating,
                }],
                events: Vec::new(),
            });
            assert_eq!(view.effects.len(), 2);
            assert!(matches!(view.effects[0], EffectView::WakeAt { at_ms: 42 }));
            // No `..`: this fails to compile if an HTTP payload field enters the view.
            let EffectView::RunHttpTask {
                token,
                mutating: actual,
            } = &view.effects[1]
            else {
                panic!("HTTP task must become an opaque Rust task");
            };
            assert_eq!(*token, u64::MAX);
            assert_eq!(*actual, mutating);
        }
    }

    #[test]
    fn web_auth_success_preserves_callback_and_discards_spurious_system_error() {
        let outcome: Outcome = OutcomeInput::WebAuthOpened {
            token: u64::MAX,
            callback_url: Some("keelune-test://callback?code=synthetic-code".to_owned()),
            error: None,
            system_error: Some(SystemErrorView {
                domain: SystemErrorDomainView::Cocoa,
                code: -1,
            }),
        }
        .into();
        assert!(
            outcome
                == Outcome::WebAuthOpened {
                    token: u64::MAX,
                    result: Ok(Zeroizing::new(
                        "keelune-test://callback?code=synthetic-code".to_owned()
                    )),
                },
            "successful web authorization must preserve the opaque callback"
        );
        assert_eq!(outcome.system_error(), None);
    }

    #[test]
    fn web_auth_failures_override_callback_and_preserve_system_detail() {
        for (view, error) in [
            (WebAuthErrorView::Cancelled, WebAuthError::Cancelled),
            (WebAuthErrorView::Unsupported, WebAuthError::Unsupported),
            (WebAuthErrorView::Failed, WebAuthError::Failed),
        ] {
            let outcome: Outcome = OutcomeInput::WebAuthOpened {
                token: u64::MAX,
                callback_url: Some("keelune-test://callback?code=synthetic-code".to_owned()),
                error: Some(view),
                system_error: Some(SystemErrorView {
                    domain: SystemErrorDomainView::Cocoa,
                    code: -1,
                }),
            }
            .into();
            let (receipt, detail) = outcome.into_parts();
            assert!(
                receipt
                    == Outcome::WebAuthOpened {
                        token: u64::MAX,
                        result: Err(error),
                    },
                "web authorization failure must not become callback success"
            );
            assert_eq!(
                detail,
                Some(SystemErrorDetail::new(SystemErrorDomain::Cocoa, -1))
            );
        }
        let missing: Outcome = OutcomeInput::WebAuthOpened {
            token: u64::MAX,
            callback_url: None,
            error: None,
            system_error: Some(SystemErrorView {
                domain: SystemErrorDomainView::Cocoa,
                code: -1,
            }),
        }
        .into();
        let (receipt, detail) = missing.into_parts();
        assert!(
            receipt
                == Outcome::WebAuthOpened {
                    token: u64::MAX,
                    result: Err(WebAuthError::Failed),
                },
            "missing web authorization callback must fail"
        );
        assert_eq!(
            detail,
            Some(SystemErrorDetail::new(SystemErrorDomain::Cocoa, -1))
        );
    }

    #[test]
    fn missing_http_task_does_not_publish_a_duplicate_receipt() {
        let reply = run_http_task(u64::MAX, 0);
        assert!(!reply.changed);
        assert!(reply.effects.is_empty());
        assert!(reply.events.is_empty());
    }

    #[test]
    fn image_effect_views_preserve_atomic_parameters() {
        assert!(matches!(
            EffectView::from(Effect::ClipboardReadImage {
                token: u64::MAX,
                max_edge_px: 4096,
                max_bytes: 10_485_760,
            }),
            EffectView::ClipboardReadImage {
                token: u64::MAX,
                max_edge_px: 4096,
                max_bytes: 10_485_760,
            }
        ));
        for display_id in [None, Some(u32::MAX)] {
            assert!(matches!(
                EffectView::from(Effect::CaptureScreenImage {
                    token: u64::MAX,
                    display_id,
                    exclude_self: true,
                    max_edge_px: 2048,
                    max_bytes: 2_097_152,
                }),
                EffectView::CaptureScreenImage {
                    token: u64::MAX,
                    display_id: actual,
                    exclude_self: true,
                    max_edge_px: 2048,
                    max_bytes: 2_097_152,
                } if actual == display_id
            ));
        }
    }

    #[test]
    fn image_outcome_inputs_preserve_bytes_and_failures_without_false_success() {
        for screen in [false, true] {
            let input = |bytes, error| {
                let system_error = Some(SystemErrorView {
                    domain: SystemErrorDomainView::Posix,
                    code: 13,
                });
                if screen {
                    OutcomeInput::ScreenImageCaptured {
                        token: u64::MAX,
                        bytes,
                        error,
                        system_error,
                    }
                } else {
                    OutcomeInput::ClipboardImageRead {
                        token: u64::MAX,
                        bytes,
                        error,
                        system_error,
                    }
                }
            };
            let expected = |result| {
                if screen {
                    Outcome::ScreenImageCaptured {
                        token: u64::MAX,
                        result,
                    }
                } else {
                    Outcome::ClipboardImageRead {
                        token: u64::MAX,
                        result,
                    }
                }
            };
            let success: Outcome = input(Some(vec![0, 255, 13]), None).into();
            assert!(success == expected(Ok(Zeroizing::new(vec![0, 255, 13]))));
            assert_eq!(success.system_error(), None);
            for (view, kind) in [
                (ImageReadErrorView::Empty, ImageReadError::Empty),
                (ImageReadErrorView::TooLarge, ImageReadError::TooLarge),
                (
                    ImageReadErrorView::PermissionDenied,
                    ImageReadError::PermissionDenied,
                ),
                (ImageReadErrorView::Cancelled, ImageReadError::Cancelled),
                (ImageReadErrorView::Unavailable, ImageReadError::Unavailable),
                (ImageReadErrorView::Unsupported, ImageReadError::Unsupported),
                (ImageReadErrorView::Failed, ImageReadError::Failed),
            ] {
                let failure: Outcome = input(Some(vec![1, 2]), Some(view)).into();
                let (receipt, detail) = failure.into_parts();
                assert_eq!(receipt, expected(Err(kind)));
                assert_eq!(
                    detail,
                    Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 13))
                );
            }
            let missing: Outcome = input(None, None).into();
            assert_eq!(
                missing.into_parts().0,
                expected(Err(ImageReadError::Failed))
            );
        }
    }

    #[test]
    fn outcome_input_maps_system_errors_and_clipboard_cleared() {
        let cases = [
            (SystemErrorDomainView::Cocoa, SystemErrorDomain::Cocoa, -100),
            (SystemErrorDomainView::Posix, SystemErrorDomain::Posix, 13),
            (
                SystemErrorDomainView::LocalAuthentication,
                SystemErrorDomain::LocalAuthentication,
                -2,
            ),
            (
                SystemErrorDomainView::OsStatus,
                SystemErrorDomain::OsStatus,
                -25300,
            ),
            (
                SystemErrorDomainView::AndroidBiometric,
                SystemErrorDomain::AndroidBiometric,
                7,
            ),
            (
                SystemErrorDomainView::AndroidKeystore,
                SystemErrorDomain::AndroidKeystore,
                2,
            ),
            (SystemErrorDomainView::Win32, SystemErrorDomain::Win32, 5),
            (
                SystemErrorDomainView::HResult,
                SystemErrorDomain::HResult,
                -2147024891,
            ),
        ];
        for (domain_view, domain_core, code) in cases {
            let outcome: Outcome = OutcomeInput::FileRead {
                token: 7,
                read: None,
                error: Some(FileErrorView::PermissionDenied),
                system_error: Some(SystemErrorView {
                    domain: domain_view,
                    code,
                }),
            }
            .into();
            assert_eq!(
                outcome.system_error(),
                Some(SystemErrorDetail::new(domain_core, code))
            );
            assert_eq!(
                outcome.into_parts().0,
                Outcome::FileRead {
                    token: 7,
                    result: Err(FileError::PermissionDenied),
                }
            );
        }

        let ok_outcome: Outcome = OutcomeInput::OpenFilePicked {
            token: 8,
            file: None,
            error: None,
            system_error: Some(SystemErrorView {
                domain: SystemErrorDomainView::Posix,
                code: 5,
            }),
        }
        .into();
        assert_eq!(ok_outcome.system_error(), None);

        for (view, result) in [
            (
                ClipboardClearResultView::Cleared,
                ClipboardClearResult::Cleared,
            ),
            (
                ClipboardClearResultView::OwnerChanged,
                ClipboardClearResult::OwnerChanged,
            ),
            (
                ClipboardClearResultView::Failed,
                ClipboardClearResult::Failed,
            ),
        ] {
            let outcome: Outcome = OutcomeInput::ClipboardCleared {
                token: 9,
                result: view,
                system_error: Some(SystemErrorView {
                    domain: SystemErrorDomainView::Posix,
                    code: 5,
                }),
            }
            .into();
            let (receipt, detail) = outcome.into_parts();
            assert_eq!(receipt, Outcome::ClipboardCleared { token: 9, result });
            assert_eq!(
                detail,
                (result == ClipboardClearResult::Failed)
                    .then_some(SystemErrorDetail::new(SystemErrorDomain::Posix, 5))
            );
        }
    }

    #[test]
    fn keychain_get_maps_interactive_flag_without_prompt_string() {
        for interactive in [false, true] {
            assert!(matches!(
                EffectView::from(Effect::KeychainGet {
                    token: 77,
                    account: "synthetic-account".into(),
                    interactive,
                }),
                EffectView::KeychainGet {
                    token: 77,
                    account,
                    interactive: actual,
                } if account == "synthetic-account" && actual == interactive
            ));
        }
    }

    #[test]
    fn missing_file_outcome_payload_propagates_unexpected_without_synthesizing_business_error() {
        let reference = Outcome::from(OutcomeInput::ReferenceCreated {
            token: 1,
            file: None,
            error: None,
            system_error: None,
        });
        assert_eq!(
            reference.into_parts().0,
            Outcome::ReferenceCreated {
                token: 1,
                result: Err(FileError::Unexpected),
            }
        );

        let read = Outcome::from(OutcomeInput::FileRead {
            token: 2,
            read: None,
            error: None,
            system_error: None,
        });
        assert_eq!(
            read.into_parts().0,
            Outcome::FileRead {
                token: 2,
                result: Err(FileError::Unexpected),
            }
        );

        let written = Outcome::from(OutcomeInput::NewFileWritten {
            token: 3,
            created: None,
            error: None,
            system_error: None,
        });
        assert_eq!(
            written.into_parts().0,
            Outcome::NewFileWritten {
                token: 3,
                result: Err(FileError::Unexpected),
            }
        );
    }

    #[test]
    fn missing_display_name_roundtrips_across_file_outcome_inputs_and_views() {
        let picked_open: Outcome = OutcomeInput::OpenFilePicked {
            token: 21,
            file: Some(FileSelectionView {
                reference: "open-ref".into(),
                display_name: None,
                directory: None,
                writable: Some(true),
            }),
            error: None,
            system_error: None,
        }
        .into();
        assert_eq!(
            picked_open,
            Outcome::OpenFilePicked {
                token: 21,
                result: Ok(Some(keelune_core::FileSelection {
                    reference: "open-ref".into(),
                    display_name: None,
                    directory: None,
                    writable: Some(true),
                })),
            }
        );

        let dropped: Outcome = OutcomeInput::ReferenceCreated {
            token: 22,
            file: Some(FileSelectionView {
                reference: "drop-ref".into(),
                display_name: None,
                directory: Some("/syn".into()),
                writable: None,
            }),
            error: None,
            system_error: None,
        }
        .into();
        assert_eq!(
            dropped,
            Outcome::ReferenceCreated {
                token: 22,
                result: Ok(keelune_core::FileSelection {
                    reference: "drop-ref".into(),
                    display_name: None,
                    directory: Some("/syn".into()),
                    writable: None,
                }),
            }
        );

        let picked_save: Outcome = OutcomeInput::SaveFilePicked {
            token: 23,
            grant: Some(SaveGrantView {
                token: "grant-none".into(),
                display_name: None,
                directory: None,
                destination_identity: None,
            }),
            error: None,
            system_error: None,
        }
        .into();
        assert_eq!(
            picked_save,
            Outcome::SaveFilePicked {
                token: 23,
                result: Ok(Some(keelune_core::SaveGrant {
                    token: "grant-none".into(),
                    display_name: None,
                    directory: None,
                    destination_identity: None,
                })),
            }
        );

        let created: Outcome = OutcomeInput::NewFileWritten {
            token: 24,
            created: Some(CreatedFileView {
                reference: "created-none".into(),
                display_name: None,
                directory: None,
                identity: None,
            }),
            error: None,
            system_error: None,
        }
        .into();
        assert_eq!(
            created,
            Outcome::NewFileWritten {
                token: 24,
                result: Ok(keelune_core::CreatedFile {
                    reference: "created-none".into(),
                    display_name: None,
                    directory: None,
                    identity: None,
                }),
            }
        );

        let key_saved = CreatedKeyFileStateView::from(keelune_core::CreatedKeyFileState::Saved {
            display_name: None,
        });
        assert!(matches!(
            key_saved,
            CreatedKeyFileStateView::Saved { display_name: None }
        ));
        let key_uncertain =
            CreatedKeyFileStateView::from(keelune_core::CreatedKeyFileState::Uncertain {
                display_name: None,
            });
        assert!(matches!(
            key_uncertain,
            CreatedKeyFileStateView::Uncertain { display_name: None }
        ));
    }
}
