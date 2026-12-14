//! Platform outcome routing, late receipt cleanup, and one-shot effect claiming.
use super::quick_unlock::PendingQuick;
use super::*;

enum OwnedOutcome {
    Handled(Reply),
    Unhandled(Box<Outcome>),
}

impl Core {
    pub(super) fn release_late_file_receipt(
        &self,
        state: &mut State,
        token: Token,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        if let Some(
            op @ (DiagnosticOp::AttachmentExport
            | DiagnosticOp::CreateVault
            | DiagnosticOp::DiagnosticExport
            | DiagnosticOp::SafeSave
            | DiagnosticOp::VaultImport
            | DiagnosticOp::VaultExport),
        ) = state.files.receipt_diagnostics.operation(token)
        {
            state.record_late_receipt(token, op, system_error);
        }
        match outcome {
            Outcome::OpenFilePicked {
                result: Ok(Some(file)),
                ..
            }
            | Outcome::ReferenceCreated {
                result: Ok(file), ..
            } => {
                self.release_access_refs(state, vec![file.reference], reply);
            }
            Outcome::SaveFilePicked {
                result: Ok(Some(grant)),
                ..
            } if !state.grant_is_owned(&grant.token) => {
                reply
                    .effects
                    .push(Effect::DiscardSaveGrant { grant: grant.token });
            }
            Outcome::NewFileWritten { result, .. } => {
                state.files.retired_new_writes.remove(&token);
                if let Ok(file) = result {
                    self.release_access_refs(state, vec![file.reference], reply);
                }
            }
            _ => {}
        }
    }

    /// Route the receipt to the operation that issued its token.
    pub fn report(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let (outcome, detail) = outcome.into_parts();
        let clipboard = if let Outcome::ClipboardWritten { token, .. } = &outcome {
            Some(*token)
        } else {
            None
        };
        let wake = matches!(outcome, Outcome::Woke);
        self.track_access(|| {
            let (handled, mut reply) = self.autofill_outcome(&outcome, now_ms);
            if !handled {
                reply.append(self.report_inner(outcome.with_system_error(detail), now_ms));
            }
            self.autofill_after_report(now_ms, clipboard, wake, &mut reply);
            reply
        })
    }

    fn outcome_token(outcome: &Outcome) -> Option<Token> {
        match outcome {
            Outcome::OpenFilePicked { token, .. }
            | Outcome::SaveFilePicked { token, .. }
            | Outcome::LocalIpcListening { token, .. }
            | Outcome::LocalIpcStopped { token, .. }
            | Outcome::LocalIpcSent { token, .. }
            | Outcome::LocalIpcClosed { token, .. }
            | Outcome::ReferenceCreated { token, .. }
            | Outcome::FileRead { token, .. }
            | Outcome::FileReplaced { token, .. }
            | Outcome::NewFileWritten { token, .. }
            | Outcome::KeychainStored { token, .. }
            | Outcome::KeychainRead { token, .. }
            | Outcome::KeychainDeleted { token, .. }
            | Outcome::KeychainListed { token, .. }
            | Outcome::BiometricCapability { token, .. }
            | Outcome::ClipboardWritten { token, .. }
            | Outcome::ClipboardCleared { token, .. }
            | Outcome::ClipboardImageRead { token, .. }
            | Outcome::ScreenImageCaptured { token, .. }
            | Outcome::PhotoImagePicked { token, .. }
            | Outcome::CameraImageCaptured { token, .. }
            | Outcome::UrlOpened { token, .. }
            | Outcome::WebAuthOpened { token, .. } => Some(*token),
            Outcome::Woke => None,
            Outcome::WithSystemError { outcome, .. } => Self::outcome_token(outcome),
        }
    }

    fn report_inner(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let (outcome, system_error) = outcome.into_parts();
        let Some(token) = Self::outcome_token(&outcome) else {
            return self.report_woke(&outcome, now_ms);
        };
        let owner = self.with(|state| state.tokens.owner(token));
        match self.report_owned_outcome(owner, token, outcome, system_error, now_ms) {
            OwnedOutcome::Handled(reply) => reply,
            OwnedOutcome::Unhandled(outcome) => {
                self.report_unowned_outcome(token, *outcome, system_error, now_ms)
            }
        }
    }

    fn report_woke(&self, outcome: &Outcome, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        if matches!(outcome, Outcome::Woke) {
            self.with(|s| {
                if s.unlocked.as_ref().is_some_and(|u| now_ms >= u.lock_at_ms) {
                    self.lock_state(s, &mut reply, LockReason::Idle);
                }
                if s.timers
                    .clip
                    .as_ref()
                    .is_some_and(|clip| clip.owner.is_some() && now_ms >= clip.clear_at_ms)
                {
                    s.retire_clip(DiagnosticReason::ClipboardTimeout, &mut reply.effects);
                }
                if s.connections
                    .dropbox_auth
                    .expire_if_due(&mut s.tokens, now_ms)
                {
                    reply
                        .events
                        .push(Event::ConnectionFailed(RemoteError::AuthExpired));
                }
                reply.effects.extend(s.wake());
            });
        }
        reply
    }

    fn report_owned_outcome(
        &self,
        owner: Option<TokenOwner>,
        token: Token,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> OwnedOutcome {
        match owner {
            Some(TokenOwner::DropboxAuth) => {
                if self.with(|state| state.connections.dropbox_auth.owns(&outcome)) {
                    OwnedOutcome::Handled(self.report_dropbox_auth(outcome, now_ms))
                } else {
                    OwnedOutcome::Unhandled(Box::new(outcome))
                }
            }
            Some(TokenOwner::Remote) => {
                if self.with(|state| state.connections.remote.owns(&outcome)) {
                    OwnedOutcome::Handled(self.report_remote_receipt(outcome, now_ms))
                } else {
                    OwnedOutcome::Unhandled(Box::new(outcome))
                }
            }
            Some(TokenOwner::Access) => {
                OwnedOutcome::Handled(self.report_access_receipt(outcome, system_error, now_ms))
            }
            Some(TokenOwner::Create) => {
                OwnedOutcome::Handled(self.report_creation(outcome, system_error, now_ms))
            }
            Some(TokenOwner::Save) => {
                OwnedOutcome::Handled(self.report_save_receipt(outcome, system_error))
            }
            Some(TokenOwner::AttachmentExport) => {
                OwnedOutcome::Handled(self.report_export_receipt(outcome, system_error))
            }
            Some(TokenOwner::VaultImport) => {
                OwnedOutcome::Handled(self.report_vault_import_receipt(outcome, system_error))
            }
            Some(TokenOwner::VaultExport) => {
                OwnedOutcome::Handled(self.report_vault_export_receipt(outcome, system_error))
            }
            Some(TokenOwner::DiagnosticExport) => {
                OwnedOutcome::Handled(self.report_diagnostic_export_receipt(outcome, system_error))
            }
            Some(TokenOwner::DraftAttachmentPicker) => {
                OwnedOutcome::Handled(self.report_attachment_receipt(outcome))
            }
            Some(TokenOwner::TotpSetup) => {
                OwnedOutcome::Handled(self.report_totp_setup_receipt(outcome, now_ms))
            }
            Some(TokenOwner::CredentialKeyPicker) => OwnedOutcome::Handled(
                self.with(|state| self.receive_credential_picker(state, outcome)),
            ),
            _ => self.report_host_outcome(owner, token, outcome, system_error, now_ms),
        }
    }

    fn report_host_outcome(
        &self,
        owner: Option<TokenOwner>,
        token: Token,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> OwnedOutcome {
        match owner {
            Some(TokenOwner::BiometricCapability) => {
                if let Outcome::BiometricCapability { token, method } = outcome {
                    self.with(|s| {
                        if s.access.capability_query == Some(token) {
                            s.tokens.remove(token);
                            if !s.access.stopped {
                                s.access.capability_query = None;
                                s.access.biometric = method;
                            }
                        }
                    });
                }
                OwnedOutcome::Handled(Reply::default())
            }
            Some(TokenOwner::ConnectionDelete) => {
                OwnedOutcome::Handled(self.report_connection_delete(outcome))
            }
            Some(TokenOwner::ConnectionStore) => match outcome {
                Outcome::KeychainStored { token, result } => {
                    OwnedOutcome::Handled(self.finish_connection_store(token, result))
                }
                other => OwnedOutcome::Unhandled(Box::new(other)),
            },
            Some(TokenOwner::QuickUnlock) => OwnedOutcome::Handled(
                self.report_quick_unlock_outcome(token, outcome, system_error, now_ms),
            ),
            Some(TokenOwner::KeychainSweep) => match outcome {
                Outcome::KeychainListed { token, result } => {
                    OwnedOutcome::Handled(self.finish_sweep(token, result))
                }
                other => OwnedOutcome::Unhandled(Box::new(other)),
            },
            Some(TokenOwner::Clipboard) => {
                self.report_clipboard_outcome(outcome, system_error, now_ms)
            }
            Some(TokenOwner::WebsiteOpen) => {
                OwnedOutcome::Handled(self.report_website_open(outcome))
            }
            Some(TokenOwner::RetiredFile) => OwnedOutcome::Handled(self.with(|state| {
                state.tokens.remove(token);
                let mut reply = Reply::default();
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                reply
            })),
            _ => OwnedOutcome::Unhandled(Box::new(outcome)),
        }
    }

    fn report_connection_delete(&self, outcome: Outcome) -> Reply {
        let mut reply = Reply::default();
        if let Outcome::KeychainDeleted { token, result } = outcome {
            self.with(|state| {
                if state.connections.deletes.remove(&token) {
                    state.tokens.remove(token);
                    if result.is_err() {
                        reply
                            .events
                            .push(Event::ConnectionFailed(RemoteError::Keychain));
                    }
                }
            });
        }
        reply
    }

    fn report_quick_unlock_outcome(
        &self,
        token: Token,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        match outcome {
            Outcome::KeychainStored { token, result } => {
                self.finish_quick_store(token, result, system_error)
            }
            Outcome::KeychainRead { token, result } => {
                self.finish_quick_read(token, result, system_error, now_ms)
            }
            other => {
                let mut reply = Reply::default();
                self.with(|state| {
                    self.release_late_file_receipt(state, token, other, system_error, &mut reply);
                });
                reply
            }
        }
    }

    fn report_clipboard_outcome(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> OwnedOutcome {
        match outcome {
            Outcome::ClipboardWritten {
                token,
                clipboard_token,
            } => {
                let mut reply = Reply::default();
                self.with(|s| {
                    s.finish_clipboard_write(token, clipboard_token, now_ms, &mut reply);
                    reply.effects.extend(s.wake());
                });
                OwnedOutcome::Handled(reply)
            }
            Outcome::ClipboardCleared { token, result } => {
                let mut reply = Reply::default();
                self.with(|s| {
                    s.finish_clipboard_clear(token, result, system_error, &mut reply);
                });
                OwnedOutcome::Handled(reply)
            }
            other => OwnedOutcome::Unhandled(Box::new(other)),
        }
    }

    fn report_website_open(&self, outcome: Outcome) -> Reply {
        let mut reply = Reply::default();
        if let Outcome::UrlOpened { token, opened } = outcome {
            self.with(|s| {
                if let Some(vault) = s.unlocked.as_mut()
                    && vault
                        .pending_url
                        .take_if(|url| url.token == token && url.claimed)
                        .is_some()
                {
                    s.tokens.remove(token);
                    if !opened {
                        reply.events.push(Event::WebsiteOpenFailed);
                    }
                }
            });
        }
        reply
    }

    fn report_unowned_outcome(
        &self,
        token: Token,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        match outcome {
            Outcome::ClipboardWritten {
                token,
                clipboard_token: Some(clipboard_token),
            } => self.with(|s| {
                s.finish_clipboard_write(token, Some(clipboard_token), now_ms, &mut reply);
                reply.effects.extend(s.wake());
            }),
            Outcome::OpenFilePicked { .. }
            | Outcome::ReferenceCreated { .. }
            | Outcome::SaveFilePicked { .. }
            | Outcome::NewFileWritten { .. }
            | Outcome::FileRead { .. }
            | Outcome::FileReplaced { .. } => self.with(|state| {
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
            }),
            _ => {}
        }
        reply
    }

    pub fn claim_effect(&self, token: Token) -> bool {
        if let Some(allowed) = self.autofill_claim(token) {
            return allowed;
        }
        self.with(|state| {
            if state.access.stopped {
                return false;
            }
            let Some(owner) = state.tokens.owner(token) else {
                return false;
            };
            match owner {
                TokenOwner::Remote => {
                    if let Some(allowed) =
                        state.connections.remote.claim_refresh(token, state.epoch)
                    {
                        return allowed;
                    }
                    state.claim_remote_http_write(token)
                }
                TokenOwner::ConnectionStore => Self::claim_connection_store(state, token),
                TokenOwner::DiagnosticExport => state.claim_diagnostic_export_effect(token),
                TokenOwner::Clipboard => state
                    .timers
                    .clip
                    .as_mut()
                    .filter(|clip| clip.token == token)
                    .is_some_and(|clip| !std::mem::replace(&mut clip.claimed, true)),
                TokenOwner::WebsiteOpen => state
                    .unlocked
                    .as_mut()
                    .and_then(|vault| vault.pending_url.as_mut())
                    .filter(|url| url.token == token)
                    .is_some_and(|url| !std::mem::replace(&mut url.claimed, true)),
                TokenOwner::QuickUnlock => Self::claim_quick_unlock(state, token),
                TokenOwner::Create => state.claim_creation_effect(token),
                TokenOwner::Save => state.claim_save_effect(token),
                TokenOwner::AttachmentExport => state.claim_export_effect(token),
                TokenOwner::VaultExport => state.claim_vault_export_effect(token),
                TokenOwner::CredentialKeyPicker => state.claim_credential_key_write(token),
                TokenOwner::Access
                | TokenOwner::BiometricCapability
                | TokenOwner::KeychainSweep
                | TokenOwner::ConnectionDelete
                | TokenOwner::DropboxAuth
                | TokenOwner::DraftAttachmentPicker
                | TokenOwner::TotpSetup
                | TokenOwner::VaultImport
                | TokenOwner::RetiredFile => false,
            }
        })
    }

    fn claim_connection_store(state: &mut State, token: Token) -> bool {
        let Some(pending) = state
            .connections
            .pending
            .as_mut()
            .filter(|pending| pending.token == token)
        else {
            return false;
        };
        if pending.epoch != state.epoch {
            return false;
        }
        !std::mem::replace(&mut pending.claimed, true)
    }

    fn claim_quick_unlock(state: &mut State, token: Token) -> bool {
        if let Some(PendingQuick::Enable {
            token: active,
            claimed,
            ..
        }) = &mut state.quick.pending
            && *active == token
        {
            !std::mem::replace(claimed, true)
        } else {
            false
        }
    }
}
