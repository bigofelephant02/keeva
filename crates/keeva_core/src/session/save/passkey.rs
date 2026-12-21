//! Passkey creation save transaction using authenticated precheck, atomic replace, and readback.
use keepass::{
    Database,
    db::{EntryId, Times, fields},
};

use super::{Core, Error, Event, Operation, Reply, State, Token};
use crate::autofill::passkey_session::PasskeySessionError;
use crate::kdbx::writer::{WriteError, history::HistoryLimits};
use crate::passkey::{PasskeyRecord, write_record};
use crate::session::Unlocked;

#[derive(Clone)]
pub(in crate::session) struct PasskeyCreateOperation {
    pub(in crate::session) session_id: String,
    pub(in crate::session) snapshot: Token,
    pub(in crate::session) target: PasskeySaveTarget,
    pub(in crate::session) record: PasskeyRecord,
}

#[derive(Clone)]
pub(in crate::session) enum PasskeySaveTarget {
    Existing {
        entry_id: EntryId,
    },
    NewLogin {
        entry_id: EntryId,
        title: String,
        username: String,
        url: String,
    },
}

pub(crate) struct VerifiedPasskeySave {
    pub(crate) session_id: String,
    pub(crate) epoch: u64,
    pub(crate) library: String,
    pub(crate) old_snapshot: Token,
    pub(crate) new_snapshot: Token,
    pub(crate) entry_id: EntryId,
    pub(crate) credential_id_b64: String,
}

impl PasskeyCreateOperation {
    pub(super) fn revoke(&mut self) {
        self.record.scrub();
    }

    pub(super) fn entry_id(&self) -> EntryId {
        match self.target {
            PasskeySaveTarget::Existing { entry_id }
            | PasskeySaveTarget::NewLogin { entry_id, .. } => entry_id,
        }
    }

    pub(super) fn is_current(&self, vault: &Unlocked) -> bool {
        vault.snapshot == self.snapshot
    }

    pub(super) fn apply(&self, database: &mut Database) -> Result<(), WriteError> {
        let extra_bytes = self.record.private_key_pem.len()
            + self.record.credential_id_b64.len()
            + self.record.rp_id.len()
            + self.record.user_handle_b64.len()
            + self.record.username.len()
            + self
                .record
                .user_display_name
                .as_ref()
                .map_or(0, String::len);
        match &self.target {
            PasskeySaveTarget::Existing { entry_id } => {
                let entry = database.entry(*entry_id).ok_or(WriteError::Edit)?;
                let growth = entry
                    .field_edit_allocation_charge(extra_bytes, 6)
                    .ok_or(WriteError::ResourceLimit)?;
                if database
                    .heap_allocation_charge()
                    .and_then(|bytes| bytes.checked_add(growth))
                    .is_none_or(|bytes| bytes > crate::kdbx::MAX_PARSE_BYTES)
                {
                    return Err(WriteError::ResourceLimit);
                }
                let limits = HistoryLimits::read(database)?;
                let mut entry = database.entry_mut(*entry_id).ok_or(WriteError::Edit)?;
                let history = entry.history.take();
                let previous = (*entry).clone();
                entry.history = history;
                entry.history.get_or_insert_default().append_entry(previous);
                write_record(&mut entry, &self.record);
                entry.times.last_modification = Some(Times::now());
                limits.trim(database, *entry_id)
            }
            PasskeySaveTarget::NewLogin {
                entry_id,
                title,
                username,
                url,
            } => {
                let mut root = database.root_mut();
                let mut entry = root
                    .add_entry_with_id(*entry_id)
                    .map_err(|_| WriteError::Edit)?;
                entry.set_unprotected(fields::TITLE, title.as_str());
                entry.set_unprotected(fields::USERNAME, username.as_str());
                if !url.is_empty() {
                    entry.set_unprotected(fields::URL, url.as_str());
                }
                write_record(&mut entry, &self.record);
                Ok(())
            }
        }
    }

    pub(super) fn event(&self, database: &Database, session: &str) -> Option<Event> {
        Some(Event::PasskeyCreated {
            session_id: self.session_id.clone(),
            entry: format!("{session}/{}", self.entry_id().uuid()),
            group: database
                .entry(self.entry_id())?
                .parent()
                .id()
                .uuid()
                .to_string(),
        })
    }
}

impl Core {
    pub(in crate::session) fn start_passkey_create_save(
        &self,
        state: &mut State,
        session: &str,
        operation: PasskeyCreateOperation,
    ) -> Result<Reply, Error> {
        let vault = super::save_workspace(state, session)?;
        if !operation.is_current(vault) {
            return Err(Error::Stale);
        }
        let original = state.non_draft_source(session)?;
        let reply = self.start_save(
            state,
            session,
            Operation::PasskeyCreate(operation),
            original,
        )?;
        state.save.verified_passkey_create = None;
        state.save.failed_passkey_create = None;
        Ok(reply)
    }

    pub(in crate::session) fn passkey_error_from_save(error: &Error) -> PasskeySessionError {
        match error {
            Error::ExternalModification => PasskeySessionError::SaveBlocked,
            Error::OutcomeUncertain | Error::ReadbackUnavailable => {
                PasskeySessionError::ReadbackUncertain
            }
            Error::Busy => PasskeySessionError::Busy,
            Error::Stale => PasskeySessionError::Expired,
            Error::Unavailable => PasskeySessionError::ReadOnly,
            _ => PasskeySessionError::SaveFailed,
        }
    }
}

#[cfg(test)]
mod tests {
    use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
    use keepass::{
        Database, DatabaseKey,
        config::KdfConfig,
        db::{EntryId, fields},
    };
    use serde_json::json;
    use zeroize::Zeroizing;

    use super::*;
    use crate::autofill::passkey_session::{
        PasskeyAssertQueryResult, PasskeyAssertSignOutcome, PasskeyBeginCreateStatus,
        PasskeyBlockReason, PasskeyCreateConfirm, PasskeyCreateTarget, PasskeyRequestContext,
        PasskeySessionError,
    };
    use crate::passkey::{
        FIELD_PRIVATE_KEY_PEM, create_passkey_artifact, crypto::resolve_caller_origin,
        parse_create_options, read_record, write_record,
    };
    use crate::session::{Effect, FileError, FileIdentity, FileRead, Outcome};

    fn browser_create_req(rp_id: &str, username: &str) -> PasskeyRequestContext {
        PasskeyRequestContext {
            request_json: json!({
                "rp": { "id": rp_id, "name": "Example" },
                "user": {
                    "id": URL_SAFE_NO_PAD.encode([0x12u8; 16]),
                    "name": username,
                    "displayName": "Alice"
                },
                "challenge": URL_SAFE_NO_PAD.encode([0x33u8; 32]),
                "pubKeyCredParams": [{ "type": "public-key", "alg": -7 }]
            })
            .to_string(),
            client_data_hash: None,
            app_id: Some("com.android.chrome".into()),
            raw_verified_origin: Some(format!("https://login.{rp_id}")),
            apk_cert_sha256: None,
        }
    }

    fn browser_assert_req(rp_id: &str) -> PasskeyRequestContext {
        PasskeyRequestContext {
            request_json: json!({
                "rpId": rp_id,
                "challenge": URL_SAFE_NO_PAD.encode([0x44u8; 32])
            })
            .to_string(),
            client_data_hash: None,
            app_id: Some("com.android.chrome".into()),
            raw_verified_origin: Some(format!("https://login.{rp_id}")),
            apk_cert_sha256: None,
        }
    }

    fn fixture_with_passkey(rp_id: &str) -> (Vec<u8>, EntryId, String) {
        let caller = resolve_caller_origin(
            Some("com.android.chrome"),
            Some(&format!("https://login.{rp_id}")),
            None,
        )
        .unwrap();
        let req = browser_create_req(rp_id, "old-alice@example.com");
        let parsed = parse_create_options(&req.request_json, &caller).unwrap();
        let (record, _) = create_passkey_artifact(&parsed, &caller, None).unwrap();
        let old_pem = record.private_key_pem.to_string();

        let mut db = Database::new();
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let entry_id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "Example");
            entry.set_unprotected(fields::USERNAME, "old-alice@example.com");
            entry.set_unprotected(fields::URL, format!("https://login.{rp_id}"));
            write_record(&mut entry, &record);
            entry.id()
        };
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
        )
        .unwrap();
        (bytes, entry_id, old_pem)
    }

    fn read_effect(core: &Core, reply: Reply, bytes: &[u8], identity: &FileIdentity) -> Reply {
        let token = reply
            .effects
            .into_iter()
            .find_map(|effect| match effect {
                Effect::ReadFile { token, .. } => Some(token),
                _ => None,
            })
            .expect("expected ReadFile effect");
        core.report_save_receipt(
            Outcome::FileRead {
                token,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(bytes.to_vec()),
                    identity: Some(identity.clone()),
                    writable: Some(true),
                }),
            },
            None,
        )
    }

    #[test]
    fn readonly_and_offline_cache_block_create_but_allow_login() {
        let (bytes, _, _) = fixture_with_passkey("example.com");
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );

        // Simulate read-only vault permission.
        core.with(|state| {
            state.access.target.as_mut().unwrap().read_only = true;
        });
        assert!(matches!(
            core.passkey_begin_create_status(&browser_create_req("example.com", "a@b.c"), 100),
            PasskeyBeginCreateStatus::Blocked {
                reason: PasskeyBlockReason::ReadOnly
            }
        ));
        let preview = core
            .passkey_prepare_create(&browser_create_req("example.com", "a@b.c"), 100)
            .unwrap();
        assert!(!preview.can_save);
        assert_eq!(preview.block_reason, Some(PasskeyBlockReason::ReadOnly));
        assert_eq!(
            core.passkey_confirm_create(
                &PasskeyCreateConfirm {
                    session_id: preview.session_id,
                    target: PasskeyCreateTarget::NewLogin {
                        title: "Example".into(),
                        username: "a@b.c".into(),
                        url: "https://example.com".into(),
                    },
                    overwrite_confirmed: false,
                },
                101,
            )
            .err(),
            Some(PasskeySessionError::ReadOnly)
        );
        // Login still works on read-only vault.
        let query = core.passkey_query_assert(&browser_assert_req("example.com"), 102);
        let token = match query {
            PasskeyAssertQueryResult::Candidates { items, .. } => items[0].token.clone(),
            other => panic!("expected candidates, got {other:?}"),
        };
        assert!(matches!(
            core.passkey_sign_assert(&token, None, 103),
            Ok(PasskeyAssertSignOutcome::Signed { .. })
        ));

        // Simulate offline read-only cache.
        core.with(|state| {
            state.access.target.as_mut().unwrap().read_only = false;
            state.unlocked.as_mut().unwrap().source_mode = crate::remote::SourceMode::OfflineCache;
        });
        assert!(matches!(
            core.passkey_begin_create_status(&browser_create_req("example.com", "a@b.c"), 110),
            PasskeyBeginCreateStatus::Blocked {
                reason: PasskeyBlockReason::OfflineCache
            }
        ));
        let query2 = core.passkey_query_assert(&browser_assert_req("example.com"), 111);
        assert!(matches!(
            query2,
            PasskeyAssertQueryResult::Candidates { .. }
        ));
    }

    #[test]
    fn active_draft_blocks_passkey_create_and_existing_overwrite_moves_old_key_to_history() {
        let (bytes, entry_id, old_pem) = fixture_with_passkey("example.com");
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );
        let session = core.workspace_start(1).unwrap().session;
        let entry_ref = format!("{session}/{}", entry_id.uuid());

        // Active draft blocks creation.
        let draft = core
            .begin_draft(&session, crate::draft::Target::Existing(entry_ref.clone()))
            .unwrap();
        assert!(matches!(
            core.passkey_begin_create_status(&browser_create_req("example.com", "new@b.c"), 100),
            PasskeyBeginCreateStatus::Blocked {
                reason: PasskeyBlockReason::DraftActive
            }
        ));
        core.discard_draft(&session, &draft.revision).unwrap();

        // Binding existing entry with an existing passkey requires overwrite confirmation.
        let preview = core
            .passkey_prepare_create(&browser_create_req("example.com", "new@example.com"), 200)
            .unwrap();
        assert!(preview.can_save);
        assert!(preview.candidates[0].has_existing_passkey);
        assert_eq!(
            core.passkey_confirm_create(
                &PasskeyCreateConfirm {
                    session_id: preview.session_id.clone(),
                    target: PasskeyCreateTarget::Existing {
                        entry_id: entry_ref.clone(),
                    },
                    overwrite_confirmed: false,
                },
                201,
            )
            .err(),
            Some(PasskeySessionError::OverwriteConfirmationRequired)
        );

        // Confirmed overwrite saves new key, moves old key into KDBX Entry History,
        // and only releases registration JSON after verified readback.
        let reply = core
            .passkey_confirm_create(
                &PasskeyCreateConfirm {
                    session_id: preview.session_id.clone(),
                    target: PasskeyCreateTarget::Existing {
                        entry_id: entry_ref,
                    },
                    overwrite_confirmed: true,
                },
                202,
            )
            .unwrap();
        assert_eq!(
            core.passkey_take_create_response(&preview.session_id, 203)
                .err(),
            Some(PasskeySessionError::ReadbackUncertain)
        );

        let identity = FileIdentity {
            scope: "test".into(),
            value: "fixture".into(),
        };
        let reply = read_effect(&core, reply, &bytes, &identity);
        let (replace_token, candidate) = reply
            .effects
            .into_iter()
            .find_map(|e| match e {
                Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
                _ => None,
            })
            .unwrap();
        let decoded = Database::open(
            &mut candidate.as_slice(),
            DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
        )
        .unwrap();
        let saved = decoded.entry(entry_id).unwrap();
        assert!(saved.fields[FIELD_PRIVATE_KEY_PEM].is_protected());
        assert_ne!(
            read_record(&saved)
                .unwrap()
                .unwrap()
                .private_key_pem
                .as_str(),
            old_pem
        );
        let history = saved
            .history
            .as_ref()
            .expect("old passkey moved to history");
        assert_eq!(
            history.get_entries().last().unwrap().fields[FIELD_PRIVATE_KEY_PEM].get(),
            &old_pem
        );

        assert!(core.claim_effect(replace_token));
        let published = FileIdentity {
            scope: "test".into(),
            value: "published".into(),
        };
        let reply = core.report_save_receipt(
            Outcome::FileReplaced {
                token: replace_token,
                result: Ok(Some(published.clone())),
            },
            None,
        );
        let _ = read_effect(&core, reply, &candidate, &published);
        let receipt_json = core
            .passkey_take_create_response(&preview.session_id, 204)
            .expect("verified readback releases registration JSON");
        assert!(receipt_json.contains("\"attestationObject\""));
    }

    #[test]
    fn outcome_uncertain_never_releases_receipt() {
        let (bytes, _, _) = fixture_with_passkey("example.com");
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );
        let preview = core
            .passkey_prepare_create(&browser_create_req("other.example", "u@other.example"), 100)
            .unwrap();
        let reply = core
            .passkey_confirm_create(
                &PasskeyCreateConfirm {
                    session_id: preview.session_id.clone(),
                    target: PasskeyCreateTarget::NewLogin {
                        title: "Other".into(),
                        username: "u@other.example".into(),
                        url: "https://other.example".into(),
                    },
                    overwrite_confirmed: false,
                },
                101,
            )
            .unwrap();
        let identity = FileIdentity {
            scope: "test".into(),
            value: "fixture".into(),
        };
        let reply = read_effect(&core, reply, &bytes, &identity);
        let (replace_token, candidate) = reply
            .effects
            .into_iter()
            .find_map(|e| match e {
                Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
                _ => None,
            })
            .unwrap();
        assert!(core.claim_effect(replace_token));
        let reply = core.report_save_receipt(
            Outcome::FileReplaced {
                token: replace_token,
                result: Err(FileError::OutcomeUncertain),
            },
            None,
        );
        let reply = read_effect(&core, reply, &candidate, &identity);
        assert!(!reply.events.iter().any(|event| matches!(
            event,
            crate::session::Event::Save(super::super::Event::PasskeyCreated { .. })
        )));
        core.with(|state| {
            assert!(state.save.verified_passkey_create.is_none());
        });
        assert_eq!(
            core.passkey_take_create_response(&preview.session_id, 102)
                .err(),
            Some(PasskeySessionError::ReadbackUncertain)
        );
    }

    #[test]
    fn lock_scrubs_pending_passkey_private_key_and_session() {
        let (bytes, _, _) = fixture_with_passkey("example.com");
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );
        let preview = core
            .passkey_prepare_create(&browser_create_req("other.example", "u@other.example"), 100)
            .unwrap();
        let reply = core
            .passkey_confirm_create(
                &PasskeyCreateConfirm {
                    session_id: preview.session_id.clone(),
                    target: PasskeyCreateTarget::NewLogin {
                        title: "Other".into(),
                        username: "u@other.example".into(),
                        url: "https://other.example".into(),
                    },
                    overwrite_confirmed: false,
                },
                101,
            )
            .unwrap();
        let identity = FileIdentity {
            scope: "test".into(),
            value: "fixture".into(),
        };
        let reply = read_effect(&core, reply, &bytes, &identity);
        let replace_token = reply
            .effects
            .into_iter()
            .find_map(|e| match e {
                Effect::AtomicReplace { token, .. } => Some(token),
                _ => None,
            })
            .unwrap();
        assert!(core.claim_effect(replace_token));

        // Locking while the write is in-flight scrubs pending private key material and clears session.
        core.lock();
        core.with(|state| {
            let pending = state
                .save
                .pending
                .as_ref()
                .expect("claimed write retains tracking");
            let Operation::PasskeyCreate(op) = &pending.operation else {
                panic!("expected PasskeyCreate operation");
            };
            assert!(op.record.private_key_pem.is_empty());
            assert!(op.record.credential_id.is_empty());
            assert!(state.save.verified_passkey_create.is_none());
        });
        assert_eq!(
            core.passkey_take_create_response(&preview.session_id, 103)
                .err(),
            Some(PasskeySessionError::Locked)
        );
    }

    #[test]
    fn native_android_app_assert_requires_explicit_confirmation() {
        let (bytes, _, _) = fixture_with_passkey("example.com");
        let core = Core::new();
        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().into());
        crate::session::tests::unlock_fixture(
            &core,
            dir.path(),
            &bytes,
            crate::session::tests::PASSWORD,
            0,
        );
        let req = PasskeyRequestContext {
            request_json: json!({
                "rpId": "example.com",
                "challenge": URL_SAFE_NO_PAD.encode([0x55u8; 32])
            })
            .to_string(),
            client_data_hash: None,
            app_id: Some("com.example.app".into()),
            raw_verified_origin: None,
            apk_cert_sha256: Some([0x77u8; 32]),
        };
        let PasskeyAssertQueryResult::Candidates {
            origin_verified_by_browser,
            items,
            ..
        } = core.passkey_query_assert(&req, 100)
        else {
            panic!("expected candidates");
        };
        assert!(!origin_verified_by_browser);
        assert!(items[0].requires_confirmation);
        assert!(matches!(
            core.passkey_sign_assert(&items[0].token, None, 101),
            Ok(PasskeyAssertSignOutcome::NeedsConfirmation { .. })
        ));
        let confirm = core.passkey_confirm_assert(&items[0].token, 102).unwrap();
        assert!(matches!(
            core.passkey_sign_assert(&items[0].token, Some(&confirm), 103),
            Ok(PasskeyAssertSignOutcome::Signed { .. })
        ));
    }
}
