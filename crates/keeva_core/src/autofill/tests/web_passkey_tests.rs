use super::*;
use crate::passkey::{
    create_passkey_artifact, crypto::resolve_caller_origin, parse_create_options, write_record,
};
use crate::{
    PasskeyCreateConfirm, PasskeyCreateTarget, PasskeyRequestContext, PasskeySessionError,
    WebPasskeyCreatePhase,
};
use keepass::{Database, DatabaseKey, db::fields};

fn create_json() -> String {
    json!({"rp":{"id":"example.invalid","name":"Synthetic Example"},
        "user":{"id":URL_SAFE_NO_PAD.encode([12;16]),"name":"synthetic-user","displayName":"Synthetic User"},
        "challenge":URL_SAFE_NO_PAD.encode([33;32]),"pubKeyCredParams":[{"type":"public-key","alg":-7}]}).to_string()
}
fn assert_json() -> String {
    json!({"rpId":"example.invalid","challenge":URL_SAFE_NO_PAD.encode([44;32])}).to_string()
}
fn fixture() -> Vec<u8> {
    let mut database = Database::open(
        &mut crate::session::tests::fixture().as_slice(),
        DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
    )
    .unwrap();
    let caller = resolve_caller_origin(None, Some("https://example.invalid"), None).unwrap();
    let parsed = parse_create_options(&create_json(), &caller).unwrap();
    let (record, _) = create_passkey_artifact(&parsed, &caller, None).unwrap();
    {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic Passkey");
        entry.set_unprotected(fields::USERNAME, "synthetic-user");
        entry.set_unprotected(fields::URL, "https://example.invalid");
        write_record(&mut entry, &record);
    }
    let mut bytes = Vec::new();
    database
        .save(
            &mut bytes,
            DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
        )
        .unwrap();
    bytes
}
fn setup63() -> (Arc<Core>, tempfile::TempDir, TransportState, Vec<u8>) {
    let bytes = fixture();
    let (core, dir, client) = setup_with_fixture(Arc::new(FakeClock::new(NOW)), 63, &bytes);
    (core, dir, client, bytes)
}
fn send(core: &Core, client: &mut TransportState, value: Value) -> Vec<Value> {
    let reply = receive(core, command(client, value));
    deliver(core, reply)
        .iter()
        .map(|frame| plaintext(client, frame))
        .collect()
}
fn begin_create(core: &Core, client: &mut TransportState) -> crate::WebPasskeyCreateView {
    let replies = send(
        core,
        client,
        json!({"type":"passkeyCreateBegin","requestId":request_id(),"context":context(),"requestJson":create_json()}),
    );
    assert_eq!(replies[0]["type"], "passkeyCreatePending");
    let view = core.web_passkey_create_view().unwrap();
    assert_eq!(
        core.web_passkey_create_view().unwrap().session_id,
        view.session_id
    );
    assert!(view.can_save);
    assert_eq!(view.phase, WebPasskeyCreatePhase::PendingConfirm);
    assert_eq!(view.origin_label, "https://example.invalid");
    view
}
fn confirm_new(view: &crate::WebPasskeyCreateView) -> PasskeyCreateConfirm {
    PasskeyCreateConfirm {
        session_id: view.session_id.clone(),
        overwrite_confirmed: false,
        target: PasskeyCreateTarget::NewLogin {
            title: "Synthetic New".into(),
            username: "synthetic-user".into(),
            url: "https://example.invalid".into(),
        },
    }
}
fn read(core: &Core, reply: Reply, bytes: &[u8], value: &str) -> Reply {
    let token = reply
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .expect("authenticated read requested");
    core.report(
        Outcome::FileRead {
            token,
            result: Ok(crate::FileRead {
                bytes: Zeroizing::new(bytes.to_vec()),
                identity: Some(crate::FileIdentity {
                    scope: "test".into(),
                    value: value.into(),
                }),
                writable: Some(true),
            }),
        },
        NOW,
    )
}
fn replace(
    core: &Core,
    reply: Reply,
    original: &[u8],
    uncertain: bool,
) -> (Reply, Zeroizing<Vec<u8>>) {
    assert!(
        !reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::LocalIpcSend { .. })),
        "no browser receipt at confirmation"
    );
    let prepared = read(core, reply, original, "fixture");
    let (token, candidate) = prepared
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
            _ => None,
        })
        .unwrap();
    assert!(core.claim_effect(token));
    let result = if uncertain {
        Err(crate::FileError::OutcomeUncertain)
    } else {
        Ok(Some(crate::FileIdentity {
            scope: "test".into(),
            value: "published".into(),
        }))
    };
    let after_replace = core.report(Outcome::FileReplaced { token, result }, NOW);
    assert!(
        !after_replace
            .effects
            .iter()
            .any(|e| matches!(e, Effect::LocalIpcSend { .. })),
        "atomic replace is not a registration receipt"
    );
    (after_replace, candidate)
}
fn query_token(core: &Core, client: &mut TransportState) -> String {
    let replies = send(
        core,
        client,
        json!({"type":"passkeyAssertQuery","requestId":request_id(),"context":context(),"requestJson":assert_json()}),
    );
    assert_eq!(replies[0]["type"], "passkeyCandidates");
    assert_eq!(replies[0]["rpId"], "example.invalid");
    assert!(replies[0]["items"][0].get("credentialId").is_none());
    replies[0]["items"][0]["entryToken"]
        .as_str()
        .unwrap()
        .to_owned()
}

#[test]
fn web_passkey_capability31_is_rejected_and63_is_supported() {
    let (core, _dir, mut client) = setup_with_capabilities(Arc::new(FakeClock::new(NOW)), 31);
    let replies = send(
        &core,
        &mut client,
        json!({"type":"passkeyAssertQuery","requestId":request_id(),"context":context(),"requestJson":assert_json()}),
    );
    assert_eq!(replies[0]["code"], "unsupported");
    let (core, _dir, mut client, _) = setup63();
    query_token(&core, &mut client);
}
#[test]
fn web_passkey_assert_sign_is_context_bound_and_single_use() {
    let (core, _dir, mut client, _) = setup63();
    let token = query_token(&core, &mut client);
    let mut changed = context();
    changed["documentId"] = json!("different-document");
    changed["topDocumentId"] = json!("different-document");
    let denied = send(
        &core,
        &mut client,
        json!({"type":"passkeyAssertSign","requestId":request_id(),"context":changed,"entryToken":token}),
    );
    assert_eq!(denied[0]["code"], "invalidToken");
    let signed = send(
        &core,
        &mut client,
        json!({"type":"passkeyAssertSign","requestId":request_id(),"context":context(),"entryToken":token}),
    );
    assert_eq!(signed[0]["type"], "passkeySigned");
    let response: Value =
        serde_json::from_str(signed[0]["responseJson"].as_str().unwrap()).unwrap();
    let client_data: Value = serde_json::from_slice(
        &URL_SAFE_NO_PAD
            .decode(response["response"]["clientDataJSON"].as_str().unwrap())
            .unwrap(),
    )
    .unwrap();
    assert_eq!(client_data["origin"], "https://example.invalid");
    let repeat = send(
        &core,
        &mut client,
        json!({"type":"passkeyAssertSign","requestId":request_id(),"context":context(),"entryToken":token}),
    );
    assert_eq!(repeat[0]["code"], "invalidToken");
}
#[test]
fn web_passkey_assert_locked_unlock_resumes_original_request() {
    let (core, _dir, mut client, bytes) = setup63();
    let frames = deliver(&core, core.lock());
    for frame in frames {
        plaintext(&mut client, &frame);
    }
    let locked = send(
        &core,
        &mut client,
        json!({"type":"passkeyAssertQuery","requestId":request_id(),"context":context(),"requestJson":assert_json()}),
    );
    assert_eq!(locked[0]["type"], "locked");
    let activate = receive(
        &core,
        command(
            &mut client,
            json!({"type":"passkeyUnlock","requestId":request_id(),"context":context()}),
        ),
    );
    assert!(activate.effects.contains(&Effect::ActivateWindow));
    let id = core.access_view().target.unwrap().id;
    let unlock = core.submit_access_at(
        crate::AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(crate::session::tests::PASSWORD.into()),
        },
        NOW,
    );
    let resumed = read(&core, unlock, &bytes, "fixture");
    let frames = deliver(&core, resumed);
    assert!(
        frames
            .iter()
            .any(|f| plaintext(&mut client, f)["type"] == "passkeyCandidates")
    );
}
#[test]
fn web_passkey_create_receipt_requires_authenticated_readback_and_new_snapshot() {
    let (core, _dir, mut client, bytes) = setup63();
    let view = begin_create(&core, &mut client);
    let old_snapshot = core.with(|s| s.unlocked.as_ref().unwrap().snapshot);
    let pending = core.confirm_web_passkey_create(confirm_new(&view));
    assert_eq!(
        core.web_passkey_create_view().unwrap().phase,
        WebPasskeyCreatePhase::Saving
    );
    let (after_replace, candidate) = replace(&core, pending, &bytes, false);
    let verified = read(&core, after_replace, &candidate, "published");
    assert_ne!(
        core.with(|s| s.unlocked.as_ref().unwrap().snapshot),
        old_snapshot
    );
    let replies: Vec<_> = deliver(&core, verified)
        .iter()
        .map(|f| plaintext(&mut client, f))
        .collect();
    assert_eq!(replies[0]["type"], "invalidate");
    assert_eq!(replies[0]["preserveRequestId"], request_id());
    assert_eq!(replies[1]["type"], "passkeyCreated");
    let response: Value =
        serde_json::from_str(replies[1]["responseJson"].as_str().unwrap()).unwrap();
    assert!(response["response"]["attestationObject"].is_string());
    assert!(matches!(
        core.web_passkey_create_view().unwrap().phase,
        WebPasskeyCreatePhase::Completed { .. }
    ));
    let dismissed = core.cancel_web_passkey_create(&view.session_id);
    assert!(core.web_passkey_create_view().is_none());
    assert!(
        !dismissed
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::LocalIpcSend { .. })),
        "dismissing completed registration must not send another browser error"
    );
}
#[test]
fn web_passkey_existing_overwrite_requires_confirmation() {
    let (core, _dir, mut client, bytes) = setup63();
    let view = begin_create(&core, &mut client);
    let existing = view
        .candidates
        .iter()
        .find(|c| c.has_existing_passkey)
        .unwrap();
    let mut confirm = PasskeyCreateConfirm {
        session_id: view.session_id.clone(),
        target: PasskeyCreateTarget::Existing {
            entry_id: existing.entry_id.clone(),
        },
        overwrite_confirmed: false,
    };
    let denied = core.confirm_web_passkey_create(confirm.clone());
    let replies: Vec<_> = deliver(&core, denied)
        .iter()
        .map(|f| plaintext(&mut client, f))
        .collect();
    assert_eq!(replies[0]["code"], "overwriteConfirmationRequired");
    confirm.overwrite_confirmed = true;
    let (after_replace, candidate) = replace(
        &core,
        core.confirm_web_passkey_create(confirm),
        &bytes,
        false,
    );
    let verified = read(&core, after_replace, &candidate, "published");
    let replies: Vec<_> = deliver(&core, verified)
        .iter()
        .map(|f| plaintext(&mut client, f))
        .collect();
    assert!(replies.iter().any(|r| r["type"] == "passkeyCreated"));
    core.with(|s| {
        let open = s.unlocked.as_ref().unwrap();
        let entry = crate::session::workspace::entry_ref(open, &existing.entry_id).unwrap();
        assert!(
            entry
                .history
                .as_ref()
                .is_some_and(|h| !h.get_entries().is_empty())
        );
    });
}
#[test]
fn web_passkey_uncertain_save_never_releases_registration() {
    let (core, _dir, mut client, bytes) = setup63();
    let view = begin_create(&core, &mut client);
    let (after_replace, candidate) = replace(
        &core,
        core.confirm_web_passkey_create(confirm_new(&view)),
        &bytes,
        true,
    );
    let uncertain = read(&core, after_replace, &candidate, "fixture");
    let replies: Vec<_> = deliver(&core, uncertain)
        .iter()
        .map(|f| plaintext(&mut client, f))
        .collect();
    assert!(!replies.iter().any(|r| r["type"] == "passkeyCreated"));
    assert!(replies.iter().any(|r| r["code"] == "readbackUncertain"));
    assert_eq!(
        core.web_passkey_create_view().unwrap().phase,
        WebPasskeyCreatePhase::ReadbackUncertain
    );
}
#[test]
fn web_passkey_cancel_and_lock_revoke_already_encrypted_assertion() {
    for lock in [false, true] {
        let (core, _dir, mut client, _) = setup63();
        let token = query_token(&core, &mut client);
        let reply = receive(
            &core,
            command(
                &mut client,
                json!({"type":"passkeyAssertSign","requestId":request_id(),"context":context(),"entryToken":token}),
            ),
        );
        let token = reply
            .effects
            .iter()
            .find_map(|e| match e {
                Effect::LocalIpcSend { token, .. } => Some(*token),
                _ => None,
            })
            .unwrap();
        if lock {
            core.lock();
        } else {
            receive(
                &core,
                command(
                    &mut client,
                    json!({"type":"cancel","requestId":request_id()}),
                ),
            );
        }
        assert!(
            !core.claim_effect(token),
            "encrypted assertion cannot leave after revocation"
        );
    }
}
#[test]
fn web_passkey_top_level_origin_and_strict_commands_are_required() {
    let (core, _dir, mut client, _) = setup63();
    let mut frame = context();
    frame["frameId"] = json!(1);
    let replies = send(
        &core,
        &mut client,
        json!({"type":"passkeyCreateBegin","requestId":request_id(),"context":frame,"requestJson":create_json()}),
    );
    assert_eq!(replies[0]["code"], "invalidOrigin");
    let reply = receive(
        &core,
        command(
            &mut client,
            json!({"type":"passkeyAssertQuery","requestId":request_id(),"context":context(),"requestJson":assert_json(),"origin":"https://attacker.invalid"}),
        ),
    );
    assert!(
        reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::LocalIpcClose { .. }))
    );
}
#[test]
fn web_passkey_android_receipts_remain_owned_by_android() {
    let (core, _dir, _client, bytes) = setup63();
    let request = PasskeyRequestContext {
        request_json: create_json(),
        client_data_hash: None,
        app_id: Some("com.android.chrome".into()),
        raw_verified_origin: Some("https://example.invalid".into()),
        apk_cert_sha256: None,
    };
    let preview = core.passkey_prepare_create(&request, NOW).unwrap();
    let confirm = PasskeyCreateConfirm {
        session_id: preview.session_id.clone(),
        overwrite_confirmed: false,
        target: PasskeyCreateTarget::NewLogin {
            title: "Synthetic Android".into(),
            username: "synthetic-user".into(),
            url: "https://example.invalid".into(),
        },
    };
    let pending = core.passkey_confirm_create(&confirm, NOW).unwrap();
    let (after_replace, candidate) = replace(&core, pending, &bytes, false);
    let receipt = read(&core, after_replace, &candidate, "published");
    assert!(
        receipt
            .effects
            .iter()
            .filter(|e| matches!(e, Effect::LocalIpcSend { .. }))
            .count()
            <= 1,
        "only invalidation, not web receipt"
    );
    core.with(|s| {
        assert_eq!(
            s.save.verified_passkey_create.as_ref().unwrap().session_id,
            preview.session_id
        )
    });
    assert!(
        core.passkey_take_create_response(&preview.session_id, NOW)
            .unwrap()
            .contains("attestationObject")
    );
    core.with(|s| {
        s.save.failed_passkey_create = Some((
            "synthetic-android-failure".into(),
            PasskeySessionError::SaveFailed,
        ))
    });
    core.autofill_sync_appearance();
    core.with(|s| {
        assert_eq!(
            s.save.failed_passkey_create.as_ref().unwrap().0,
            "synthetic-android-failure"
        )
    });
}
fn assert_confirm_blocked(
    core: &Core,
    client: &mut TransportState,
    view: &crate::WebPasskeyCreateView,
    expected: &str,
) {
    let reply = core.confirm_web_passkey_create(confirm_new(view));
    assert!(
        !reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::ReadFile { .. } | Effect::AtomicReplace { .. }))
    );
    let replies: Vec<_> = deliver(core, reply)
        .iter()
        .map(|f| plaintext(client, f))
        .collect();
    assert_eq!(replies[0]["code"], expected);
}

#[test]
fn web_passkey_write_restrictions_block_create_but_allow_assertion() {
    for restriction in [0, 1, 2] {
        let (core, _dir, mut client, _) = setup63();
        core.with(|s| match restriction {
            0 => s.access.target.as_mut().unwrap().read_only = true,
            1 => s.unlocked.as_mut().unwrap().source_mode = crate::remote::SourceMode::OfflineCache,
            _ => (),
        });
        if restriction == 2 {
            let view = begin_create(&core, &mut client);
            core.begin_draft(
                &view.session,
                crate::draft::Target::Existing(view.candidates[0].entry_id.clone()),
            )
            .unwrap();
            assert!(!core.web_passkey_create_view().unwrap().can_save);
            assert_confirm_blocked(&core, &mut client, &view, "draftActive");
            let cancelled = core.cancel_web_passkey_create(&view.session_id);
            for f in deliver(&core, cancelled) {
                plaintext(&mut client, &f);
            }
            query_token(&core, &mut client);
            continue;
        }
        let replies = send(
            &core,
            &mut client,
            json!({"type":"passkeyCreateBegin","requestId":request_id(),"context":context(),"requestJson":create_json()}),
        );
        assert_eq!(replies[0]["type"], "passkeyCreatePending");
        let view = core.web_passkey_create_view().unwrap();
        assert!(!view.can_save);
        assert_confirm_blocked(
            &core,
            &mut client,
            &view,
            if restriction == 0 {
                "readOnly"
            } else {
                "offlineCache"
            },
        );
        let cancelled = core.cancel_web_passkey_create(&view.session_id);
        let replies: Vec<_> = deliver(&core, cancelled)
            .iter()
            .map(|f| plaintext(&mut client, f))
            .collect();
        assert!(replies.is_empty(), "failed creation was already reported");
        query_token(&core, &mut client);
    }
}
#[test]
fn web_passkey_deadlines_revoke_queued_assertion_without_wall_advance() {
    let clock = Arc::new(FakeClock::new(NOW));
    let (core, _dir, mut client) = setup_with_fixture(clock.clone(), 63, &fixture());
    let token = query_token(&core, &mut client);
    let reply = receive(
        &core,
        command(
            &mut client,
            json!({"type":"passkeyAssertSign","requestId":request_id(),"context":context(),"entryToken":token}),
        ),
    );
    let token = reply
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::LocalIpcSend { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    clock.advance(60_000);
    assert!(!core.claim_effect(token));
}

#[test]
fn web_passkey_create_cancel_and_lock_revoke_encrypted_registration() {
    for lock in [false, true] {
        let (core, _dir, mut client, bytes) = setup63();
        let view = begin_create(&core, &mut client);
        let (after_replace, candidate) = replace(
            &core,
            core.confirm_web_passkey_create(confirm_new(&view)),
            &bytes,
            false,
        );
        let verified = read(&core, after_replace, &candidate, "published");
        let token = verified
            .effects
            .iter()
            .find_map(|e| match e {
                Effect::LocalIpcSend { token, .. } => Some(*token),
                _ => None,
            })
            .unwrap();
        assert!(matches!(
            core.web_passkey_create_view().unwrap().phase,
            WebPasskeyCreatePhase::Completed { .. }
        ));
        if lock {
            core.lock();
        } else {
            core.cancel_web_passkey_create(&view.session_id);
        }
        assert!(core.web_passkey_create_view().is_none());
        assert!(
            !core.claim_effect(token),
            "registration is revoked before the first encrypted frame may leave"
        );
    }
}
#[test]
fn web_passkey_save_failure_has_no_registration_receipt() {
    let (core, _dir, mut client, bytes) = setup63();
    let view = begin_create(&core, &mut client);
    let prepared = read(
        &core,
        core.confirm_web_passkey_create(confirm_new(&view)),
        &bytes,
        "fixture",
    );
    let token = prepared
        .effects
        .iter()
        .find_map(|e| match e {
            Effect::AtomicReplace { token, .. } => Some(*token),
            _ => None,
        })
        .unwrap();
    assert!(core.claim_effect(token));
    let failed = core.report(
        Outcome::FileReplaced {
            token,
            result: Err(crate::FileError::Io),
        },
        NOW,
    );
    let replies: Vec<_> = deliver(&core, failed)
        .iter()
        .map(|f| plaintext(&mut client, f))
        .collect();
    assert!(replies.iter().any(|r| r["code"] == "saveFailed"));
    assert!(!replies.iter().any(|r| r["type"] == "passkeyCreated"));
    assert_eq!(
        core.web_passkey_create_view().unwrap().phase,
        WebPasskeyCreatePhase::Failed {
            error: PasskeySessionError::SaveFailed
        }
    );
}
#[test]
fn web_passkey_request_budget_and_single_create_are_bounded() {
    let (core, _dir, mut client, _) = setup63();
    let view = begin_create(&core, &mut client);
    let another = URL_SAFE_NO_PAD.encode([99; 16]);
    let busy = send(
        &core,
        &mut client,
        json!({"type":"passkeyCreateBegin","requestId":another,"context":context(),"requestJson":create_json()}),
    );
    assert_eq!(busy[0]["code"], "busy");
    assert_eq!(
        core.web_passkey_create_view().unwrap().session_id,
        view.session_id
    );
    let cancelled = core.cancel_web_passkey_create(&view.session_id);
    let replies: Vec<_> = deliver(&core, cancelled)
        .iter()
        .map(|f| plaintext(&mut client, f))
        .collect();
    assert_eq!(replies[0]["code"], "cancelled");
    assert!(core.web_passkey_create_view().is_none());
    for n in 0..8 {
        let id = URL_SAFE_NO_PAD.encode([n; 16]);
        let candidates = send(
            &core,
            &mut client,
            json!({"type":"passkeyAssertQuery","requestId":id,"context":context(),"requestJson":assert_json()}),
        );
        assert_eq!(candidates[0]["type"], "passkeyCandidates");
    }
    let busy = send(
        &core,
        &mut client,
        json!({"type":"passkeyAssertQuery","requestId":another,"context":context(),"requestJson":assert_json()}),
    );
    assert_eq!(busy[0]["code"], "busy");
}
#[test]
fn web_passkey_create_locked_unlock_preserves_request_and_preview() {
    let (core, _dir, mut client, bytes) = setup63();
    let frames = deliver(&core, core.lock());
    for frame in frames {
        plaintext(&mut client, &frame);
    }
    let locked = send(
        &core,
        &mut client,
        json!({"type":"passkeyCreateBegin","requestId":request_id(),"context":context(),"requestJson":create_json()}),
    );
    assert_eq!(locked[0]["type"], "locked");
    assert!(core.web_passkey_create_view().is_none());
    let mut changed = context();
    changed["tabId"] = json!(2);
    let denied = send(
        &core,
        &mut client,
        json!({"type":"passkeyUnlock","requestId":request_id(),"context":changed}),
    );
    assert_eq!(denied[0]["code"], "invalidRequest");
    let activate = receive(
        &core,
        command(
            &mut client,
            json!({"type":"passkeyUnlock","requestId":request_id(),"context":context()}),
        ),
    );
    assert!(activate.effects.contains(&Effect::ActivateWindow));
    let id = core.access_view().target.unwrap().id;
    let unlock = core.submit_access_at(
        crate::AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(crate::session::tests::PASSWORD.into()),
        },
        NOW,
    );
    let resumed = read(&core, unlock, &bytes, "fixture");
    let replies: Vec<_> = deliver(&core, resumed)
        .iter()
        .map(|f| plaintext(&mut client, f))
        .collect();
    assert!(replies.iter().any(|r| r["type"] == "passkeyCreatePending"));
    let view = core.web_passkey_create_view().unwrap();
    assert_eq!(view.request_id, request_id());
    assert_eq!(
        core.web_passkey_create_view().unwrap().session_id,
        view.session_id
    );
}

#[test]
fn web_passkey_new_create_preview_wins_over_terminal_flow() {
    for terminal in ["completed", "failed", "uncertain"] {
        let (core, _dir, mut client, bytes) = setup63();
        let old = begin_create(&core, &mut client);
        let confirmed = core.confirm_web_passkey_create(confirm_new(&old));
        let settled = if terminal == "failed" {
            let prepared = read(&core, confirmed, &bytes, "fixture");
            let token = prepared
                .effects
                .iter()
                .find_map(|e| match e {
                    Effect::AtomicReplace { token, .. } => Some(*token),
                    _ => None,
                })
                .unwrap();
            assert!(core.claim_effect(token));
            core.report(
                Outcome::FileReplaced {
                    token,
                    result: Err(crate::FileError::Io),
                },
                NOW,
            )
        } else {
            let (after_replace, candidate) =
                replace(&core, confirmed, &bytes, terminal == "uncertain");
            read(
                &core,
                after_replace,
                &candidate,
                if terminal == "uncertain" {
                    "fixture"
                } else {
                    "published"
                },
            )
        };
        for frame in deliver(&core, settled) {
            plaintext(&mut client, &frame);
        }
        let next_id = URL_SAFE_NO_PAD.encode([99; 16]);
        assert!(
            next_id > request_id(),
            "regression requires terminal flow to sort first"
        );
        let pending = send(
            &core,
            &mut client,
            json!({"type":"passkeyCreateBegin","requestId":next_id,"context":context(),"requestJson":create_json()}),
        );
        assert_eq!(pending[0]["type"], "passkeyCreatePending");
        let view = core.web_passkey_create_view().unwrap();
        assert_eq!(
            view.request_id, next_id,
            "new pending preview must win over {terminal}"
        );
        assert_ne!(view.session_id, old.session_id);
        assert_eq!(view.phase, WebPasskeyCreatePhase::PendingConfirm);
        if terminal == "uncertain" {
            assert!(!view.can_save);
            assert_eq!(
                view.block_reason,
                Some(crate::PasskeyBlockReason::SaveBlocked)
            );
        } else {
            assert!(view.can_save);
        }
        let cancelled = core.cancel_web_passkey_create(&view.session_id);
        for frame in deliver(&core, cancelled) {
            plaintext(&mut client, &frame);
        }
        assert_eq!(
            core.web_passkey_create_view().unwrap().session_id,
            old.session_id,
            "terminal flow metadata is retained"
        );
    }
}

#[test]
fn web_passkey_create_view_recovers_after_initial_draft_is_discarded() {
    let (core, _dir, mut client, _) = setup63();
    let request = PasskeyRequestContext {
        request_json: create_json(),
        client_data_hash: None,
        app_id: None,
        raw_verified_origin: Some("https://example.invalid".into()),
        apk_cert_sha256: None,
    };
    let candidate = core
        .passkey_prepare_create(&request, NOW)
        .unwrap()
        .candidates[0]
        .entry_id
        .clone();
    let session = core.workspace_start(1).unwrap().session;
    let draft = core
        .begin_draft(&session, crate::draft::Target::Existing(candidate))
        .unwrap();
    let pending = send(
        &core,
        &mut client,
        json!({"type":"passkeyCreateBegin","requestId":request_id(),"context":context(),"requestJson":create_json()}),
    );
    assert_eq!(pending[0]["type"], "passkeyCreatePending");
    let before = core.web_passkey_create_view().unwrap();
    assert!(!before.can_save);
    assert_eq!(
        before.block_reason,
        Some(crate::PasskeyBlockReason::DraftActive)
    );
    core.discard_draft(&session, &draft.revision).unwrap();
    let after = core.web_passkey_create_view().unwrap();
    assert_eq!(after.session_id, before.session_id);
    assert!(
        after.can_save,
        "discarded draft must stop blocking the same create session"
    );
    assert_eq!(after.block_reason, None);
}
