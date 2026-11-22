//! Real encrypted workspace transactions, capability lifetime and retry semantics.
use super::structural_history_export_tests::Fixture;
use super::*;
use crate::api::*;
use attachment_staging::*;
fn fixture() -> Fixture {
    let mut db = keepass::db::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    db.root_mut()
        .add_entry()
        .set_unprotected("Title", "synthetic original");
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        keepass::DatabaseKey::new().with_password("fixture-only"),
    )
    .unwrap();
    Fixture::new_with_credentials(
        &bytes,
        UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        },
    )
}
fn stage(f: &Fixture, name: &str, bytes: &[u8]) -> String {
    let r = f.request();
    let mut token = [0u8; 65];
    let code = unsafe {
        kl_local_stage_attachment(
            r.host_handle,
            r.writer,
            r.session_handle,
            r.epoch,
            r.registration,
            name.as_ptr(),
            name.len(),
            bytes.as_ptr(),
            bytes.len(),
            token.as_mut_ptr(),
            token.len(),
        )
    };
    assert_eq!(code, 0, "synthetic attachment staging failed");
    String::from_utf8(token[..64].to_vec()).unwrap()
}
fn revision(f: &Fixture) -> u64 {
    crate::api::query_save_state(f.request()).unwrap().revision
}
fn id(f: &Fixture) -> String {
    let c = f.owner();
    c.host.page(c.token, 0, 100).unwrap().entries[0].id.clone()
}
fn workspace(id: Option<String>, token: String) -> BridgeEntryWorkspace {
    let mut fields = vec![BridgeEntryFieldInput {
        name: "Title".into(),
        value: "synthetic changed".into(),
        protected: None,
        remove: false,
    }];
    if id.is_none() {
        fields.push(BridgeEntryFieldInput {
            name: "Keeplune.Type".into(),
            value: "login".into(),
            protected: Some(false),
            remove: false,
        });
    }
    BridgeEntryWorkspace {
        id,
        group: None,
        tags: Some(vec!["synthetic".into()]),
        fields,
        remove_attachments: Vec::new(),
        attachment_tokens: vec![token],
    }
}
#[test]
fn recorded_source_conflict_keeps_the_unaccepted_attachment_and_revision() {
    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let token = stage(&f, "synthetic-conflict.bin", b"synthetic");
    let context = f.owner();
    context.host.record_save_conflict(context.token).unwrap();
    let expected = revision(&f);

    assert!(matches!(
        crate::api::commit_entry_workspace(
            f.request(),
            expected,
            workspace(Some(id(&f)), token.clone()),
        ),
        Err(BridgeSaveError::ExternalModification)
    ));
    assert_eq!(revision(&f), expected);
    assert!(contains_for_test(&token));
    discard(&f.request(), &[token]).unwrap();
}

pub(super) fn commit_staged_attachment(
    request: BridgeSafeSaveRequest,
    revision: u64,
    entry: String,
    token: String,
) -> Result<BridgeSaveState, BridgeSaveError> {
    crate::api::commit_entry_workspace(
        request,
        revision,
        BridgeEntryWorkspace {
            id: Some(entry),
            group: None,
            tags: None,
            fields: Vec::new(),
            remove_attachments: Vec::new(),
            attachment_tokens: vec![token],
        },
    )
    .map(|result| result.state)
}

#[test]
fn unchanged_draft_at_its_exact_revision_never_borrows_a_writer() {
    use std::future::ready;
    let f = fixture();
    let request = f.request();
    let read = |revision| futures::executor::block_on(run_draft_workspace_commit(
        BridgeEditingSessionIdentity {
            host: request.host_handle,
            session: request.session_handle,
            epoch: request.epoch,
        },
        revision,
        BridgeDraftWorkspaceSubmission {
            id: Some(id(&f)),
            fields: vec![BridgeDraftMutationField {
                name: "Title".into(),
                original_name: Some("Title".into()),
                value: "synthetic original".into(),
                protected: false,
                remove: false,
            }],
            ..Default::default()
        },
        None,
        None,
        |_| panic!("unchanged draft requested authorization"),
        |_, _| panic!("unchanged draft adopted a grant"),
        |_, _| panic!("unchanged draft retired a grant"),
        || panic!("unchanged draft opened a writer scope"),
        || panic!("unchanged draft closed a writer scope"),
        || Box::pin(ready(true)),
    ));
    let base = revision(&f);
    let unchanged = read(base);
    assert!(unchanged.unchanged && unchanged.receipt.is_none());
    assert_eq!(revision(&f), base);
    let stale = read(base + 1);
    assert!(!stale.unchanged);
    assert_eq!(stale.grant_error, Some(BridgeWorkspaceGrantError::Conflict));
}

fn save(f: &Fixture, n: u64) {
    crate::api::safe_save(
        f.request(),
        BridgeSafeSavePolicy {
            automatic_enabled: false,
            retention_limit: 12,
        },
        n,
    )
    .unwrap();
}
#[test]
fn shared_mutation_scope_rejects_a_revision_changed_during_cleanup() {
    use crate::mutation_flow::{SubmissionFailure, with_write_scope};
    use std::future::ready;

    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let request = f.request();
    let base = revision(&f);
    let entry_id = id(&f);
    let writer = context(request.host_handle, request.writer).unwrap();
    let scope = BridgeAttachmentRetirementScope {
        host: request.host_handle,
        session: request.session_handle,
        epoch: request.epoch,
    };
    crate::attachment_handoff::defer_close(scope, Box::new(move || {
        writer.host
            .edit_title(writer.token, writer.binding, &entry_id, "synthetic changed")
            .unwrap();
        Box::pin(ready(true))
    }))
    .unwrap();
    let result = futures::executor::block_on(with_write_scope(
        scope,
        base,
        || -> std::future::Ready<BridgeSaveScopeReply> {
            panic!("an outdated edit must not open a platform scope")
        },
        || ready(None),
        || ready(true),
        |_, _| panic!("an outdated edit must not be applied"),
    ));
    assert!(matches!(result, Err(SubmissionFailure::Scope(code)) if code == "core_10"));
}

#[test]
fn draft_attachment_scope_rechecks_revision_after_previous_cleanup() {
    use std::future::ready;

    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let request = f.request();
    let base = revision(&f);
    let entry = id(&f);
    let writer = context(request.host_handle, request.writer).unwrap();
    let scope = BridgeAttachmentRetirementScope {
        host: request.host_handle,
        session: request.session_handle,
        epoch: request.epoch,
    };
    crate::attachment_handoff::defer_close(scope, Box::new(move || {
        writer.host
            .edit_title(writer.token, writer.binding, &entry, "synthetic changed")
            .unwrap();
        Box::pin(ready(true))
    }))
    .unwrap();
    let result = futures::executor::block_on(BridgeAttachmentHandoff::new().prepare_scope(
        scope,
        base,
        None,
        |_| panic!("existing writer does not need another grant"),
        |_, _| panic!("no grant to adopt"),
        |_, _| panic!("no grant to close"),
        || panic!("a stale draft must not open a platform scope"),
        || panic!("no scope was opened for the stale draft"),
        || Box::pin(ready(true)),
    ));
    assert!(matches!(result, Err(BridgeWorkspaceGrantError::Conflict)));
}

#[test]
fn lock_during_previous_scope_cleanup_blocks_draft_writer_open() {
    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let request = f.request();
    let host = crate::hosts().get(request.host_handle).unwrap();
    let session = request.session_handle;
    crate::attachment_handoff::defer_close(
        BridgeAttachmentRetirementScope {
            host: request.host_handle,
            session,
            epoch: request.epoch,
        },
        Box::new(move || {
            host.lock(session).unwrap();
            Box::pin(std::future::ready(true))
        }),
    )
    .unwrap();
    let result = futures::executor::block_on(run_draft_workspace_commit(
        BridgeEditingSessionIdentity {
            host: request.host_handle,
            session,
            epoch: request.epoch,
        },
        revision(&f),
        BridgeDraftWorkspaceSubmission {
            id: Some(id(&f)),
            fields: vec![BridgeDraftMutationField {
                name: "Title".into(),
                original_name: Some("Title".into()),
                value: "synthetic changed".into(),
                protected: false,
                remove: false,
            }],
            ..Default::default()
        },
        None,
        None,
        |_| panic!("existing writer does not need another grant"),
        |_, _| panic!("no grant to adopt"),
        |_, _| panic!("no grant to close"),
        || panic!("lock must prevent writer scope acquisition"),
        || panic!("no writer scope was opened"),
        || Box::pin(std::future::ready(true)),
    ));
    assert_eq!(result.grant_error, Some(BridgeWorkspaceGrantError::Revoked));
    assert!(result.receipt.is_none());
}

#[test]
fn draft_attachment_tokens_are_checked_before_authorization() {
    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let request = f.request();
    let token = stage(&f, "synthetic.bin", &[1, 2, 3]);
    let base = revision(&f);
    let wrong_registration = BridgeSafeSaveRequest {
        registration: request.registration.wrapping_add(1),
        ..request
    };
    for (scope, attachment_tokens) in [
        (wrong_registration, vec![token.clone()]),
        (request, vec![token.clone(), token.clone()]),
    ] {
        let result = futures::executor::block_on(run_draft_workspace_commit(
            BridgeEditingSessionIdentity {
                host: request.host_handle,
                session: request.session_handle,
                epoch: request.epoch,
            },
            base,
            BridgeDraftWorkspaceSubmission {
                id: Some(id(&f)),
                attachment_tokens,
                ..Default::default()
            },
            Some(scope),
            Some("synthetic-selection".into()),
            |_| panic!("invalid staged tokens must not request authorization"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("invalid staged tokens must not open a writer scope"),
            || panic!("no writer scope to close"),
            || Box::pin(async { true }),
        ));
        assert_eq!(result.failure.as_deref(), Some("attachment_unavailable"));
        assert!(result.receipt.is_none());
    }
    assert_eq!(revision(&f), base);
    assert_eq!(crate::attachment_stage_store::available_names(&request, &[token]).unwrap(), ["synthetic.bin"]);
}

#[test]
fn draft_attachment_name_collision_requires_an_explicit_replacement() {
    let _gate = crate::ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let entry = id(&f);
    let name = "synthetic.bin";
    let initial = stage(&f, name, &[1]);
    let accepted = commit_staged_attachment(f.request(), revision(&f), entry.clone(), initial).unwrap();
    save(&f, accepted.revision);
    let request = f.request();
    let replacement = stage(&f, name, &[2]);
    let base = revision(&f);
    let commit = |removed_attachments| futures::executor::block_on(run_draft_workspace_commit(
        BridgeEditingSessionIdentity {
            host: request.host_handle,
            session: request.session_handle,
            epoch: request.epoch,
        },
        base,
        BridgeDraftWorkspaceSubmission {
            id: Some(entry.clone()),
            attachment_tokens: vec![replacement.clone()],
            removed_attachments,
            ..Default::default()
        },
        Some(request),
        None,
        |_| panic!("the retained scope must not request authorization"),
        |_, _| panic!("no grant to adopt"),
        |_, _| panic!("no grant to close"),
        || panic!("the retained scope must not open a second writer"),
        || panic!("the draft owns the retained writer"),
        || Box::pin(async { true }),
    ));
    let conflict = commit(Vec::new());
    assert_eq!(conflict.failure.as_deref(), Some("draft_attachment_name_conflict"));
    assert!(conflict.save_error.is_none());
    assert!(conflict.receipt.is_none());
    assert_eq!(revision(&f), base);
    assert!(contains_for_test(&replacement));

    let replaced = commit(vec![name.into()]);
    assert_eq!(replaced.receipt.unwrap().state.revision, base + 1);
    assert!(!contains_for_test(&replacement));
}

#[test]
fn typed_workspace_edit_create_and_add_accept_exact_candidate_and_consume_tokens() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for mode in ["edit", "create", "add"] {
        let f = fixture();
        let before = f.bytes();
        let n = revision(&f);
        let entry = id(&f);
        let token = stage(&f, "added.bin", &[9, 0, 253, 44]);
        let state = if mode == "add" {
            commit_staged_attachment(f.request(), n, entry.clone(), token.clone()).unwrap()
        } else {
            let result = crate::api::commit_entry_workspace(
                f.request(),
                n,
                workspace((mode == "edit").then_some(entry.clone()), token.clone()),
            )
            .unwrap();
            if mode == "edit" {
                assert!(result.entry_id == entry, "edit changed entry identity");
            } else {
                assert!(result.entry_id != entry, "create reused old entry identity");
                let c = f.owner();
                assert!(
                    c.host
                        .page(c.token, 0, 100)
                        .unwrap()
                        .entries
                        .iter()
                        .any(|e| e.id == result.entry_id)
                );
            }
            result.state
        };
        assert_eq!(state.revision, n + 1);
        assert_eq!(state.saved_revision, n);
        assert_eq!(state.phase, BridgeSavePhase::Dirty);
        assert!(f.bytes() == before, "candidate acceptance wrote original");
        assert!(
            borrow(&f.request(), &[token]).is_err(),
            "accepted token remained reusable"
        );
        assert!(f.recovery_blob().is_ok());
        save(&f, state.revision);
        let db = keepass::Database::parse(
            &f.bytes(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        assert_eq!(
            db.root().entries().count(),
            if mode == "create" { 2 } else { 1 }
        );
    }
}
#[test]
fn staged_attachments_failed_revision_duplicate_busy_cancel_and_outer_failure_are_exact() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let n = revision(&f);
    let entry = id(&f);
    let token = stage(&f, "added.bin", &[9, 0, 253, 44]);
    assert!(matches!(
        commit_staged_attachment(f.request(), n + 1, entry.clone(), token.clone()),
        Err(BridgeSaveError::Conflict)
    ));
    assert!(borrow(&f.request(), &[token.clone(), token.clone()]).is_err());
    let lease = borrow(&f.request(), std::slice::from_ref(&token)).unwrap();
    assert!(matches!(
        borrow(&f.request(), std::slice::from_ref(&token)),
        Err(Status::Conflict)
    ));
    drop(lease);
    f.set_fault(1);
    assert!(matches!(
        commit_staged_attachment(f.request(), n, entry.clone(), token.clone()),
        Err(BridgeSaveError::CommitUncertain)
    ));
    assert!(borrow(&f.request(), std::slice::from_ref(&token)).is_err());
    f.set_fault(0);
    let recovery = f.recovery_blob().unwrap();
    assert!(matches!(
        commit_staged_attachment(f.request(), n + 1, entry, token),
        Err(BridgeSaveError::InvalidHandle)
    ));
    assert_eq!(revision(&f), n + 1);
    assert!(
        f.recovery_blob().unwrap().encrypted() == recovery.encrypted(),
        "consumed token retry changed accepted recovery"
    );
    save(&f, n + 1);
    let token = stage(&f, "cancel.bin", &[]);
    discard(&f.request(), std::slice::from_ref(&token)).unwrap();
    assert!(borrow(&f.request(), &[token]).is_err());
}
#[test]
fn attachment_import_invalid_output_names_and_budget_do_not_publish_capabilities() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = fixture();
    let r = f.request();
    let name = b"safe.bin";
    let bytes = [1u8];
    let mut out = [0u8; 65];
    assert_eq!(
        unsafe {
            kl_local_stage_attachment(
                r.host_handle,
                r.writer,
                r.session_handle,
                r.epoch,
                r.registration,
                name.as_ptr(),
                name.len(),
                bytes.as_ptr(),
                1,
                std::ptr::null_mut(),
                65,
            )
        },
        1
    );
    assert_eq!(
        unsafe {
            kl_local_stage_attachment(
                r.host_handle,
                r.writer,
                r.session_handle,
                r.epoch,
                r.registration,
                name.as_ptr(),
                name.len(),
                bytes.as_ptr(),
                1,
                out.as_mut_ptr(),
                64,
            )
        },
        1
    );
    let invalid = b"../bad";
    assert_eq!(
        unsafe {
            kl_local_stage_attachment(
                r.host_handle,
                r.writer,
                r.session_handle,
                r.epoch,
                r.registration,
                invalid.as_ptr(),
                invalid.len(),
                bytes.as_ptr(),
                1,
                out.as_mut_ptr(),
                65,
            )
        },
        1
    );
    let token = stage(&f, "budget.bin", &vec![0; vault_kdbx::MAX_DATABASE_BYTES]);
    assert_eq!(
        unsafe {
            kl_local_stage_attachment(
                r.host_handle,
                r.writer,
                r.session_handle,
                r.epoch,
                r.registration,
                name.as_ptr(),
                name.len(),
                bytes.as_ptr(),
                1,
                out.as_mut_ptr(),
                65,
            )
        },
        9
    );
    discard(&r, &[token]).unwrap();
    let token = stage(&f, "empty.bin", &[]);
    assert!(borrow(&r, &[token]).is_ok());
}
#[test]
fn staged_attachment_tokens_are_cleared_on_native_lifecycle_and_late_candidate_is_rejected() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for action in [
        "lock",
        "sessions",
        "all",
        "revoke",
        "close",
        "destroy",
        "typed-close",
    ] {
        let f = fixture();
        let r = f.request();
        let n = revision(&f);
        let before = f.bytes();
        let entry = id(&f);
        let token = stage(&f, "added.bin", &[9, 0, 253, 44]);
        let authority = f
            .owner()
            .host
            .save_status(f.owner().binding)
            .unwrap()
            .authority;
        BEFORE_PREPARE.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                let code = match action {
                    "lock" => {
                        let mut status = KlSessionStatus::default();
                        unsafe { kl_session_lock(r.host_handle, r.session_handle, &mut status) }
                    }
                    "sessions" => kl_host_lock_sessions(r.host_handle),
                    "all" => kl_host_lock_all(r.host_handle),
                    "revoke" => kl_local_revoke(r.host_handle, r.writer, authority),
                    "close" => kl_local_close(r.host_handle, r.writer),
                    "destroy" => kl_host_destroy(r.host_handle),
                    "typed-close" => {
                        crate::api::abandon_vault_unlock(r.host_handle, r.session_handle, r.epoch)
                            .unwrap();
                        0
                    }
                    _ => unreachable!(),
                };
                assert_eq!(code, 0);
            }))
        });
        assert!(commit_staged_attachment(f.request(), n, entry, token.clone()).is_err());
        assert!(f.bytes() == before, "revoked workspace wrote original");
        assert!(
            !attachment_staging::contains_for_test(&token),
            "lifecycle retained staged plaintext"
        );
    }
}

#[test]
fn attachment_discard_continues_when_the_inflight_borrow_is_dropped() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = fixture();
    let token = stage(&fixture, "pending.bin", b"synthetic");
    let tokens = std::slice::from_ref(&token);
    let request = fixture.request();
    let lease = borrow(&request, tokens).unwrap();
    attachment_staging::discard(&request, tokens).unwrap();
    assert!(attachment_staging::contains_for_test(&token));
    assert!(matches!(borrow(&request, tokens), Err(Status::Conflict)));
    drop(lease);
    assert!(!attachment_staging::contains_for_test(&token));
    attachment_staging::discard(&request, tokens).unwrap();
}

#[test]
fn revoked_inflight_attachment_copies_keep_global_budget_until_zeroized_drop() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let first = fixture();
    let token = stage(
        &first,
        "old-working.bin",
        &vec![0; vault_kdbx::MAX_DATABASE_BYTES],
    );
    let old = borrow(&first.request(), std::slice::from_ref(&token)).unwrap();
    let request = first.request();
    assert_eq!(kl_local_close(request.host_handle, request.writer), 0);
    assert!(!attachment_staging::contains_for_test(&token));
    // Registry clearing has zeroized the source, but the old operation still
    // owns its copy. A new context must not bypass the global working limit.
    let next = fixture();
    let token = stage(
        &next,
        "new-working.bin",
        &vec![0; vault_kdbx::MAX_DATABASE_BYTES],
    );
    assert!(matches!(
        borrow(&next.request(), std::slice::from_ref(&token)),
        Err(Status::ResourceLimit)
    ));
    assert!(attachment_staging::contains_for_test(&token));
    // Rejected reservation did not mark the next token in-use or consume it.
    drop(old);
    let next_lease = borrow(&next.request(), std::slice::from_ref(&token)).unwrap();
    assert_eq!(next_lease.items.len(), 1);
    drop(next_lease);
    let retry = borrow(&next.request(), std::slice::from_ref(&token)).unwrap();
    assert_eq!(retry.items.len(), 1);
}

#[test]
fn workspace_group_only_move_keeps_structural_undo_but_mixed_edit_is_one_history_barrier() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for mixed in [false, true] {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let source = db.root_mut().add_group().id();
        let destination = db.root_mut().add_group().id();
        let entry;
        {
            let mut group = db.group_mut(source).unwrap();
            let mut item = group.add_entry();
            entry = item.id().uuid().to_string();
            item.set_unprotected("Title", "synthetic source");
            let prior = (*item).clone();
            item.history.get_or_insert_default().append_entry(prior);
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let f = Fixture::new_with_credentials(
            &bytes,
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        );
        let count_and_parent = |bytes: &[u8]| {
            let db = keepass::Database::parse(
                bytes,
                keepass::DatabaseKey::new().with_password("fixture-only"),
            )
            .unwrap();
            for group in db.root().groups() {
                for item in group.entries() {
                    if item.id().uuid().to_string() == entry {
                        return (
                            item.history.as_ref().map_or(0, |h| h.get_entries().len()),
                            group.id().uuid().to_string(),
                        );
                    }
                }
            }
            panic!("synthetic moved entry missing")
        };
        let baseline = count_and_parent(&bytes).0;
        let result = crate::api::commit_entry_workspace(
            f.request(),
            revision(&f),
            BridgeEntryWorkspace {
                id: Some(entry.clone()),
                group: Some(destination.uuid().to_string()),
                tags: None,
                fields: if mixed {
                    vec![BridgeEntryFieldInput {
                        name: "Title".into(),
                        value: "synthetic changed".into(),
                        protected: None,
                        remove: false,
                    }]
                } else {
                    Vec::new()
                },
                remove_attachments: Vec::new(),
                attachment_tokens: Vec::new(),
            },
        )
        .unwrap();
        assert!(result.entry_id == entry);
        save(&f, result.state.revision);
        let (count, parent) = count_and_parent(&f.bytes());
        assert_eq!(count, baseline + usize::from(mixed));
        assert!(
            parent == destination.uuid().to_string(),
            "workspace failed to move target"
        );
        let history = crate::api::query_structural_history(f.request()).unwrap();
        if mixed {
            assert!(!history.can_undo && !history.can_redo);
        } else {
            assert!(history.can_undo);
            let accepted = crate::api::execute_structural_history(
                f.request(),
                &history,
                BridgeStructuralHistoryDirection::Undo,
                BridgeSafeSavePolicy {
                    automatic_enabled: false,
                    retention_limit: 12,
                },
            )
            .unwrap();
            save(&f, accepted.revision);
            let (count, parent) = count_and_parent(&f.bytes());
            assert_eq!(count, baseline);
            assert!(
                parent == source.uuid().to_string(),
                "structural undo failed to restore source"
            );
        }
    }
}
