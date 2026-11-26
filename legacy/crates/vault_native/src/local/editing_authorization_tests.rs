//! Actual KDBX authority adoption, pending-owner cleanup and dirty reconciliation.
use super::*;
use crate::local::restore_unlock::{
    kl_restore_scope_editing_check, kl_restore_scope_editing_claim,
};
use vault_application::save::CommitOutcome;
struct AuthFixture {
    f: Fixture,
    source: u64,
    provider: Arc<RestoreLease>,
    reg: u64,
    token: SessionToken,
}
impl AuthFixture {
    fn new() -> Self {
        let (f, source, provider, reg) = prepared_mode(true);
        let token = f
            .owner()
            .host
            .unlock_source(
                &vault_kdbx::EditableKdbxCodec,
                source,
                UnlockCredentials {
                    password: Some(PASSWORD),
                    keyfile: None,
                },
            )
            .unwrap();
        Self {
            f,
            source,
            provider,
            reg,
            token,
        }
    }
    fn authorize(
        &self,
        revision: u64,
        previous: Option<(u64, u64)>,
    ) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError> {
        crate::api::authorize_vault_editing(
            self.f.request.host_handle,
            self.source,
            self.reg,
            self.token.handle,
            self.token.epoch,
            revision,
            previous.map(|p| p.0),
            previous.map(|p| p.1),
        )
    }
    fn confirm(&self, value: &BridgeEditingAuthorization) {
        crate::api::confirm_editing_authorization(
            value.host,
            value.source,
            value.registration,
            value.session_handle,
            value.epoch,
            value.writer,
            value.authority,
        )
        .unwrap();
        assert_eq!(
            kl_restore_scope_editing_claim(
                value.host,
                value.source,
                value.registration,
                KlSessionToken {
                    handle: value.session_handle,
                    epoch: value.epoch
                },
                value.writer,
                value.authority
            ),
            0
        );
    }
    fn close(&self) {
        let _ = kl_restore_scope_unregister(self.f.request.host_handle, self.reg);
    }
    fn fresh_scope(&mut self) {
        self.close();
        self.reg = register_restore(&self.f, self.source, &self.provider);
    }
    fn bind(&self) -> BridgeEditingAuthorization {
        let value = self.authorize(0, None).unwrap();
        self.confirm(&value);
        value
    }
    fn save_request(&self, value: &BridgeEditingAuthorization) -> BridgeSafeSaveRequest {
        let mut registration = 0;
        let port = KlSaveScopePort {
            abi_version: 2,
            reserved: 0,
            context: Arc::as_ptr(&self.f.provider).cast_mut().cast(),
            retain: Some(retain),
            release: Some(release),
            with_scopes: Some(scopes),
        };
        assert_eq!(
            unsafe {
                kl_local_save_port_register(
                    value.host,
                    value.writer,
                    KlSessionToken {
                        handle: value.session_handle,
                        epoch: value.epoch,
                    },
                    port,
                    &mut registration,
                )
            },
            0
        );
        BridgeSafeSaveRequest {
            host_handle: value.host,
            writer: value.writer,
            session_handle: value.session_handle,
            epoch: value.epoch,
            registration,
        }
    }
    fn dirty(&self, value: &BridgeEditingAuthorization) -> u64 {
        Self::mutate(self.save_request(value))
    }
    fn mutate(request: BridgeSafeSaveRequest) -> u64 {
        crate::api::mutate_metadata(
            request,
            0,
            BridgeVaultMetadataMutation {
                name: Some("Synthetic Pending Authorization".into()),
                history_max_items: None,
                history_max_size: None,
                recycle_bin_enabled: None,
                confirm_history_pruning: false,
            },
            policy(),
        )
        .unwrap()
        .revision
    }
}
impl Drop for AuthFixture {
    fn drop(&mut self) {
        self.close();
    }
}
#[test]
fn document_entry_session_cannot_bind_a_writer_with_a_directory_scope() {
    let (f, _, provider, old_registration) = prepared_mode(true);
    let owner = f.request.host_handle;
    assert_eq!(kl_restore_scope_unregister(owner, old_registration), 0);
    let before = f.bytes();
    let path = f.root.path().join("vault/synthetic.kdbx");
    let source = crate::document_entry::open(owner, path.to_str().unwrap()).unwrap();
    let registration = register_restore(&f, source, &provider);
    let session =
        crate::typed_unlock::attempts::unlock_and_claim(owner, source, PASSWORD, false).unwrap();
    assert!(!session.editable);
    let authorization = crate::api::authorize_vault_editing(
        owner,
        source,
        registration,
        session.session_handle,
        session.epoch,
        0,
        None,
        None,
    );
    assert!(matches!(
        authorization,
        Err(BridgeEditingAuthorizationError::UnsupportedFormat)
    ));
    assert_eq!(f.bytes(), before);
}

#[test]
fn document_file_can_use_formal_editable_unlock_and_safe_save() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, _, provider, old_registration) = prepared_mode(true);
    let owner = f.request.host_handle;
    assert_eq!(kl_restore_scope_unregister(owner, old_registration), 0);
    let path = f.root.path().join("vault/synthetic.kdbx");
    let before = f.bytes();
    let source = crate::document_entry::open(owner, path.to_str().unwrap()).unwrap();
    let reg = register_restore(&f, source, &provider);

    assert!(matches!(
        crate::typed_unlock::attempts::unlock_and_claim(
            owner,
            source,
            "wrong synthetic password",
            true
        ),
        Err(crate::api::BridgeUnlockError::AuthenticationFailed)
    ));
    assert_eq!(f.bytes(), before);
    let unlocked =
        crate::typed_unlock::attempts::unlock_and_claim(owner, source, PASSWORD, true).unwrap();
    assert!(unlocked.editable);
    let token = SessionToken {
        handle: unlocked.session_handle,
        epoch: unlocked.epoch,
    };

    let fixture = AuthFixture {
        f,
        source,
        provider,
        reg,
        token,
    };
    let authority = fixture.bind();
    let request = fixture.save_request(&authority);
    let revision = AuthFixture::mutate(BridgeSafeSaveRequest { ..request });
    assert_eq!(fixture.f.bytes(), before);
    crate::api::safe_save(request, policy(), revision).unwrap();
    assert_ne!(fixture.f.bytes(), before);

    let independent = keepass::db::Database::open(
        &mut std::fs::File::open(&path).unwrap(),
        keepass::DatabaseKey::new().with_password(PASSWORD),
    )
    .unwrap();
    assert_eq!(
        independent.meta.database_name.as_deref(),
        Some("Synthetic Pending Authorization")
    );
}

#[test]
fn typed_editing_authorization_first_bind_confirm_and_unacknowledged_cleanup() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = AuthFixture::new();
    let value = f.authorize(0, None).unwrap();
    assert!(!value.reused_writer);
    assert_eq!(value.revision, 0);
    assert_eq!(value.saved_revision, 0);
    assert_eq!(value.registration, f.reg);
    f.close();
    assert!(context(value.host, value.writer).is_err());
    assert!(f.f.owner().host.status(f.token.handle).unwrap().unlocked);
    let f = AuthFixture::new();
    let value = f.bind();
    f.close();
    assert!(context(value.host, value.writer).is_ok());
    let c = context(value.host, value.writer).unwrap();
    assert_eq!(
        c.host.save_status(c.binding).unwrap().authority,
        value.authority
    );
}
#[test]
fn typed_editing_authorization_dirty_regrant_retains_model_revision_and_old_receipt_cannot_revoke_newer()
 {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let mut f = AuthFixture::new();
    let first = f.bind();
    let revision = f.dirty(&first);
    let c = context(first.host, first.writer).unwrap();
    let blob = f.f.recovery_blob().unwrap().encoded().to_vec();
    f.fresh_scope();
    let next = f
        .authorize(revision, Some((first.writer, first.authority)))
        .unwrap();
    assert!(next.reused_writer);
    assert_eq!(next.writer, first.writer);
    assert_ne!(next.authority, first.authority);
    assert_eq!(next.revision, revision);
    assert_eq!(next.saved_revision, 0);
    f.confirm(&next);
    f.close();
    assert!(
        crate::api::abandon_editing_authorization(
            first.host,
            first.session_handle,
            first.epoch,
            first.writer,
            first.authority,
            true
        )
        .is_err()
    );
    assert_eq!(
        c.host.save_status(c.binding).unwrap().authority,
        next.authority
    );
    assert_eq!(
        c.host.save_status(c.binding).unwrap().phase,
        SavePhase::Dirty
    );
    assert!(f.f.recovery_blob().unwrap().encoded() == blob);
}
#[test]
fn typed_editing_authorization_reconcile_known_old_new_and_unknown_without_candidate_loss() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for mode in 0..3 {
        let mut f = AuthFixture::new();
        let first = f.bind();
        let revision = f.dirty(&first);
        let c = context(first.host, first.writer).unwrap();
        let blob = f.f.recovery_blob().unwrap();
        let encoded = blob.encoded().to_vec();
        let plan = c
            .host
            .save_prepare_recovery_revision(c.token, c.binding, &blob, revision)
            .unwrap();
        c.host.save_begin(plan.ticket).unwrap();
        c.host
            .save_complete(
                plan.ticket,
                CommitOutcome::Failed(StorageError::CommitUncertain),
            )
            .unwrap();
        if mode == 1 {
            std::fs::write(
                f.f.root.path().join("vault/synthetic.kdbx"),
                blob.encrypted(),
            )
            .unwrap();
        } else if mode == 2 {
            std::fs::write(f.f.root.path().join("vault/synthetic.kdbx"), f_bytes()).unwrap();
        }
        let before = f.f.bytes();
        let epoch_before = c
            .host
            .host_snapshot()
            .unwrap()
            .sources
            .iter()
            .find(|s| s.handle == f.source)
            .unwrap()
            .epoch;
        f.fresh_scope();
        let result = f.authorize(revision, Some((first.writer, first.authority)));
        if mode == 2 {
            assert!(matches!(
                result,
                Err(BridgeEditingAuthorizationError::Conflict)
            ));
            assert!(c.host.save_status(c.binding).unwrap().attempt.is_some());
            assert!(f.f.recovery_blob().unwrap().encoded() == encoded);
        } else {
            let next = result.unwrap();
            assert_eq!(next.revision, revision);
            assert_eq!(next.saved_revision, if mode == 1 { revision } else { 0 });
            assert!(next.source_epoch > epoch_before);
            f.confirm(&next);
            f.close();
            assert!(c.host.save_status(c.binding).unwrap().attempt.is_none());
        }
        assert!(f.f.bytes() == before);
    }
}
#[test]
fn typed_editing_authorization_lost_dto_outer_fail_duplicate_lock_and_unregister_revoke_exact_pending()
 {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for mode in [1, 2, 3, 4, 5, 6, 10, 11, 12] {
        let f = AuthFixture::new();
        let host = f.f.owner().host.clone();
        let owner = f.f.request.host_handle;
        let reg = f.reg;
        let source = f.source;
        let bytes = f.f.bytes();
        match mode {
            1 | 2 | 10 | 11 | 12 => f.provider.fault.store(mode, Ordering::SeqCst),
            3 => {
                *f.provider.after.lock().unwrap() = Some(Box::new(move || {
                    if kl_restore_scope_unregister(owner, reg) == 0 {
                        Ok(())
                    } else {
                        Err(Status::Internal)
                    }
                }))
            }
            5 => {
                *f.provider.after.lock().unwrap() = Some(Box::new(move || {
                    let read = host.source_read_begin(source).map_err(Status::from)?;
                    host.source_read_publish(read, &bytes)
                        .map_err(Status::from)?;
                    Ok(())
                }));
            }
            6 => {
                *f.provider.after.lock().unwrap() = Some(Box::new(move || {
                    host.shutdown();
                    Ok(())
                }));
            }
            _ => {
                *f.provider.after.lock().unwrap() =
                    Some(Box::new(move || host.lock_sessions().map_err(Status::from)))
            }
        }
        assert!(f.authorize(0, None).is_err());
        let extras = CONTEXTS
            .lock()
            .unwrap()
            .values()
            .filter(|c| c.host_handle == owner && c.token == f.token)
            .count();
        assert_eq!(extras, 0);
        if mode != 4 && mode != 5 && mode != 6 {
            assert!(f.f.owner().host.status(f.token.handle).unwrap().unlocked);
        }
    }
}
#[test]
fn typed_editing_authorization_confirm_wrong_identity_and_existing_abandon_preserve_dirty_candidate()
 {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let mut f = AuthFixture::new();
    let first = f.bind();
    let revision = f.dirty(&first);
    let c = context(first.host, first.writer).unwrap();
    let encoded = f.f.recovery_blob().unwrap().encoded().to_vec();
    f.fresh_scope();
    let next = f
        .authorize(revision, Some((first.writer, first.authority)))
        .unwrap();
    assert!(
        crate::api::confirm_editing_authorization(
            next.host,
            next.source,
            next.registration,
            next.session_handle,
            next.epoch,
            next.writer,
            next.authority + 1
        )
        .is_err()
    );
    f.close();
    assert!(context(next.host, next.writer).is_ok());
    let state = c.host.save_status(c.binding).unwrap();
    assert_eq!(state.revision, revision);
    assert_eq!(state.saved_revision, 0);
    assert!(f.f.recovery_blob().unwrap().encoded() == encoded);
}

#[test]
fn typed_editing_authorization_observer_revoked_cookie_cannot_confirm_or_take_ownership() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for reused in [false, true] {
        let mut f = AuthFixture::new();
        let value = if reused {
            let first = f.bind();
            let revision = f.dirty(&first);
            f.fresh_scope();
            f.authorize(revision, Some((first.writer, first.authority)))
                .unwrap()
        } else {
            f.authorize(0, None).unwrap()
        };
        let c = context(value.host, value.writer).unwrap();
        c.host
            .save_revoke_authority(c.binding, value.authority)
            .unwrap();
        assert!(matches!(
            crate::api::confirm_editing_authorization(
                value.host,
                value.source,
                value.registration,
                value.session_handle,
                value.epoch,
                value.writer,
                value.authority
            ),
            Err(BridgeEditingAuthorizationError::StaleEpoch)
        ));
        f.close();
        if reused {
            assert!(context(value.host, value.writer).is_ok());
            let state = c.host.save_status(c.binding).unwrap();
            assert_eq!(state.revision, value.revision);
            assert_eq!(state.saved_revision, value.saved_revision);
            assert!(f.f.recovery_blob().is_ok());
        } else {
            assert!(context(value.host, value.writer).is_err());
        }
        assert!(c.host.status(f.token.handle).unwrap().unlocked);
    }
}

fn confirm_without_platform_claim(value: &BridgeEditingAuthorization) {
    crate::api::confirm_editing_authorization(
        value.host,
        value.source,
        value.registration,
        value.session_handle,
        value.epoch,
        value.writer,
        value.authority,
    )
    .unwrap();
}
fn proof_check(value: &BridgeEditingAuthorization) -> u32 {
    kl_restore_scope_editing_check(
        value.host,
        value.source,
        value.registration,
        KlSessionToken {
            handle: value.session_handle,
            epoch: value.epoch,
        },
        value.writer,
        value.authority,
    )
}
fn proof_claim(value: &BridgeEditingAuthorization) -> u32 {
    kl_restore_scope_editing_claim(
        value.host,
        value.source,
        value.registration,
        KlSessionToken {
            handle: value.session_handle,
            epoch: value.epoch,
        },
        value.writer,
        value.authority,
    )
}

#[test]
fn ordinary_unlock_withdraws_writer_revoked_while_closing_the_attempt() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = AuthFixture::new();
    let owner = f.f.request.host_handle;
    let source = f.source;
    let registration = f.reg;
    let attempt = crate::api::prepare_unlock_attempt(owner, source).unwrap();
    let writer = std::cell::Cell::new(None);
    let withdrawn = std::cell::Cell::new(false);
    let result = futures::executor::block_on(crate::unlock_handoff::run(
        owner,
        source,
        true,
        true,
        Some(attempt),
        None,
        || {
            std::future::ready(crate::api::BridgeUnlockAuthentication {
                unlock: Some(
                    crate::api::unlock_vault(owner, source, PASSWORD.into(), true, attempt)
                        .unwrap(),
                ),
                recovery: None,
            })
        },
        |unlock| async move {
            crate::unlock_handoff::editing(
                owner,
                source,
                registration,
                unlock.session_handle,
                unlock.epoch,
                Some(0),
                None,
                None,
                |_| std::future::ready(true),
                |_| std::future::ready(true),
                || std::future::ready(true),
            )
            .await
            .ok()
        },
        |value, _| {
            writer.set(value.writer.zip(value.authority));
            std::future::ready(true)
        },
        |_| {
            withdrawn.set(true);
            std::future::ready(true)
        },
        || {
            let (writer, authority) = writer.get().unwrap();
            let context = context(owner, writer).unwrap();
            context
                .host
                .save_revoke_authority(context.binding, authority)
                .unwrap();
            assert_eq!(context.host.session_revision(context.token).unwrap(), 0);
            std::future::ready(crate::api::close_unlock_attempt(owner, source, attempt).is_ok())
        },
        || std::future::ready(true),
    ));
    assert!(matches!(
        result,
        Err(crate::api::BridgeReadError::StaleEpoch)
    ));
    assert!(withdrawn.get());
    assert!(context(owner, writer.get().unwrap().0).is_err());
    f.close();
}

#[test]
fn editing_handoff_rejects_authority_revoked_by_the_final_platform_callback() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = AuthFixture::new();
    let owner = f.f.request.host_handle;
    let host = f.f.owner().host.clone();
    let writer = std::cell::Cell::new(None);
    let result = futures::executor::block_on(crate::unlock_handoff::editing(
        owner,
        f.source,
        f.reg,
        f.token.handle,
        f.token.epoch,
        Some(0),
        None,
        None,
        |_| std::future::ready(true),
        |value| {
            let context = context(owner, value.writer).unwrap();
            host.save_revoke_authority(context.binding, value.authority)
                .unwrap();
            writer.set(Some(value.writer));
            std::future::ready(true)
        },
        || std::future::ready(true),
    ));
    assert!(matches!(
        result,
        Err(BridgeEditingAuthorizationError::StaleEpoch)
    ));
    assert!(context(owner, writer.get().unwrap()).is_err());
    assert_eq!(host.session_revision(f.token).unwrap(), 0);
    f.close();
}

#[test]
fn typed_editing_platform_proofs_require_pending_then_confirmed_exact_identity_and_single_claim() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = AuthFixture::new();
    let value = f.authorize(0, None).unwrap();
    assert_eq!(proof_check(&value), 0);
    assert_ne!(proof_claim(&value), 0);
    let token = KlSessionToken {
        handle: value.session_handle,
        epoch: value.epoch,
    };
    for (owner, source, registration, token, writer, authority) in [
        (
            value.host + 1,
            value.source,
            value.registration,
            token,
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source + 1,
            value.registration,
            token,
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration + 1,
            token,
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration,
            KlSessionToken {
                handle: token.handle,
                epoch: token.epoch + 1,
            },
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration,
            token,
            value.writer + 1,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration,
            token,
            value.writer,
            value.authority + 1,
        ),
    ] {
        assert_ne!(
            kl_restore_scope_editing_check(owner, source, registration, token, writer, authority),
            0
        );
    }
    assert_eq!(proof_check(&value), 0);
    confirm_without_platform_claim(&value);
    assert_ne!(proof_check(&value), 0);
    assert_eq!(proof_claim(&value), 0);
    assert_ne!(proof_claim(&value), 0);
    f.close();
    assert!(context(value.host, value.writer).is_ok());
}
#[test]
fn typed_editing_confirm_ack_loss_scope_close_cleans_unclaimed_and_keeps_dirty_reused_model() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = AuthFixture::new();
    let value = f.authorize(0, None).unwrap();
    confirm_without_platform_claim(&value);
    f.close();
    assert!(context(value.host, value.writer).is_err());
    assert!(f.f.owner().host.status(f.token.handle).unwrap().unlocked);
    let mut f = AuthFixture::new();
    let first = f.bind();
    let revision = f.dirty(&first);
    let encoded = f.f.recovery_blob().unwrap().encoded().to_vec();
    f.fresh_scope();
    let next = f
        .authorize(revision, Some((first.writer, first.authority)))
        .unwrap();
    confirm_without_platform_claim(&next);
    f.close();
    let c = context(next.host, next.writer).unwrap();
    let status = c.host.save_status(c.binding).unwrap();
    assert_eq!(status.revision, revision);
    assert_eq!(status.saved_revision, 0);
    assert!(f.f.recovery_blob().unwrap().encoded() == encoded);
}
#[test]
fn typed_editing_platform_claim_lock_source_refresh_observer_failure_and_shutdown_revoke() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for action in 0..4 {
        let f = AuthFixture::new();
        let value = f.authorize(0, None).unwrap();
        assert_eq!(proof_check(&value), 0);
        confirm_without_platform_claim(&value);
        let c = context(value.host, value.writer).unwrap();
        match action {
            0 => {
                c.host.lock_sessions().unwrap();
            }
            1 => {
                let read = c.host.source_read_begin(value.source).unwrap();
                c.host.source_read_publish(read, &f.f.bytes()).unwrap();
            }
            2 => {
                c.host
                    .save_revoke_authority(c.binding, value.authority)
                    .unwrap();
            }
            _ => {
                assert_eq!(crate::kl_host_destroy(value.host), 0);
            }
        }
        assert_ne!(proof_claim(&value), 0);
        f.close();
        assert!(context(value.host, value.writer).is_err());
    }
}
#[test]
fn typed_editing_ordinary_admission_same_source_cannot_create_second_writer_or_detach_dirty_one() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = AuthFixture::new();
    let first = f.bind();
    let revision = f.dirty(&first);
    let encoded = f.f.recovery_blob().unwrap().encoded().to_vec();
    let registration = register_restore(&f.f, f.source, &f.provider);
    assert!(matches!(
        crate::api::authorize_vault_editing(
            first.host,
            f.source,
            registration,
            f.token.handle,
            f.token.epoch,
            revision,
            None,
            None
        ),
        Err(BridgeEditingAuthorizationError::Conflict)
    ));
    assert_eq!(kl_restore_scope_unregister(first.host, registration), 0);
    let c = context(first.host, first.writer).unwrap();
    assert_eq!(c.host.save_status(c.binding).unwrap().revision, revision);
    assert!(f.f.recovery_blob().unwrap().encoded() == encoded);
}
