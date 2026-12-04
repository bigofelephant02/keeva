use super::{
    Clip, ClipboardClearResult, ClipboardField, ClipboardSource, DiagnosticEvent, DiagnosticLevel,
    DiagnosticOp, DiagnosticOutcome, DiagnosticReason, DiagnosticStage, Effect, Event, OpenError,
    Reply, State, SystemErrorDetail, Token,
};
use zeroize::Zeroizing;

impl State {
    pub(super) fn copy_text(
        &mut self,
        text: Zeroizing<String>,
        source: ClipboardSource,
        field: ClipboardField,
    ) -> Result<Reply, OpenError> {
        if self.unlocked.is_none() {
            return Err(OpenError::StaleSession);
        }
        let vault_id = self.access.target.as_ref().map(|v| v.id.clone());
        Ok(self.queue_clipboard_write(text, source, field, vault_id))
    }

    pub(super) fn queue_clipboard_write(
        &mut self,
        text: Zeroizing<String>,
        source: ClipboardSource,
        field: ClipboardField,
        vault_id: Option<String>,
    ) -> Reply {
        let token = self.token();
        let mut effects = vec![];
        self.pending_timeout_notice = None;
        self.retire_clip(DiagnosticReason::Superseded, &mut effects);
        let op_id = self.diagnostics.next_op_id();
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::ClipboardWrite,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(vault_id.clone()),
        );
        self.clip = Some(Clip {
            token,
            op_id,
            vault_id,
            claimed: false,
            pending_feedback: Some((source, field)),
            owner: None,
            written_at_ms: 0,
            clear_at_ms: u64::MAX,
        });
        effects.push(Effect::ClipboardWrite {
            token,
            text,
            concealed: true,
        });
        Reply {
            effects,
            events: vec![],
        }
    }

    /// Drop live clipboard state on lock, replacement, or expiry. A claimed write
    /// can still complete. Retain only correlation metadata until its receipt.
    pub(super) fn retire_clip(&mut self, reason: DiagnosticReason, effects: &mut Vec<Effect>) {
        let Some(clip) = self.clip.take() else { return };
        if let Some(owner) = clip.owner {
            if reason == DiagnosticReason::ClipboardTimeout {
                self.pending_timeout_notice = Some(clip.token);
            }
            self.request_clipboard_clear(
                clip.token,
                owner,
                clip.op_id,
                clip.vault_id,
                Some(reason),
                effects,
            );
        } else if clip.claimed && clip.pending_feedback.is_some() {
            self.receipt_diagnostics.remember(
                clip.token,
                DiagnosticOp::ClipboardWrite,
                clip.op_id,
                clip.vault_id,
            );
        }
    }

    fn request_clipboard_clear(
        &mut self,
        token: Token,
        clipboard_token: String,
        op_id: u64,
        vault_id: Option<String>,
        reason: Option<DiagnosticReason>,
        effects: &mut Vec<Effect>,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::ClipboardClear,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(vault_id.clone())
            .reason(reason),
        );
        self.receipt_diagnostics
            .remember(token, DiagnosticOp::ClipboardClear, op_id, vault_id);
        effects.push(Effect::ClipboardClearIfToken {
            token,
            clipboard_token,
        });
    }

    pub(super) fn finish_clipboard_write(
        &mut self,
        token: Token,
        owner: Option<String>,
        now_ms: u64,
        reply: &mut Reply,
    ) {
        if let Some(clip) = self
            .clip
            .as_mut()
            .filter(|clip| clip.token == token && clip.claimed)
        {
            if clip.pending_feedback.is_none() {
                return;
            }
            let (level, outcome, reason) = if owner.is_some() {
                (DiagnosticLevel::INFO, DiagnosticOutcome::Succeeded, None)
            } else {
                (
                    DiagnosticLevel::ERROR,
                    DiagnosticOutcome::Failed,
                    Some(DiagnosticReason::ClipboardWriteFailed),
                )
            };
            for stage in [DiagnosticStage::OsOutcome, DiagnosticStage::RustDecision] {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        level,
                        DiagnosticOp::ClipboardWrite,
                        stage,
                        outcome,
                        clip.op_id,
                    )
                    .vault(clip.vault_id.clone())
                    .reason(reason),
                );
            }
            reply
                .events
                .extend(clip.finish_write(owner, now_ms, self.clipboard_ms));
            return;
        }
        if let Some((op_id, vault_id)) = self
            .receipt_diagnostics
            .take(token, DiagnosticOp::ClipboardWrite)
        {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::ClipboardWrite,
                    DiagnosticStage::LateReceipt,
                    DiagnosticOutcome::Revoked,
                    op_id,
                )
                .vault(vault_id.clone()),
            );
            if let Some(owner) = owner {
                self.request_clipboard_clear(
                    token,
                    owner,
                    op_id,
                    vault_id,
                    None,
                    &mut reply.effects,
                );
            }
        } else if let Some(clipboard_token) = owner
            && self.receipt_diagnostics.operation(token) != Some(DiagnosticOp::ClipboardClear)
        {
            // A very late write still needs cleanup. Give that cleanup its own
            // token so a duplicate receipt cannot complete another pending clear.
            reply.effects.push(Effect::ClipboardClearIfToken {
                token: self.token(),
                clipboard_token,
            });
        }
    }

    pub(super) fn finish_clipboard_clear(
        &mut self,
        token: Token,
        result: ClipboardClearResult,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        if self
            .pending_timeout_notice
            .take_if(|pending| *pending == token)
            .is_some()
            && result == ClipboardClearResult::Cleared
        {
            reply.events.push(Event::ClipboardCleared);
        }
        if let Some((op_id, vault_id)) = self
            .receipt_diagnostics
            .take(token, DiagnosticOp::ClipboardClear)
        {
            let (level, outcome, reason) = match result {
                ClipboardClearResult::Cleared => {
                    (DiagnosticLevel::INFO, DiagnosticOutcome::Succeeded, None)
                }
                ClipboardClearResult::OwnerChanged => (
                    DiagnosticLevel::INFO,
                    DiagnosticOutcome::Skipped,
                    Some(DiagnosticReason::ClipboardTokenChanged),
                ),
                ClipboardClearResult::Failed => (
                    DiagnosticLevel::ERROR,
                    DiagnosticOutcome::Failed,
                    Some(DiagnosticReason::ClipboardClearFailed),
                ),
            };
            for stage in [DiagnosticStage::OsOutcome, DiagnosticStage::RustDecision] {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        level,
                        DiagnosticOp::ClipboardClear,
                        stage,
                        outcome,
                        op_id,
                    )
                    .vault(vault_id.clone())
                    .reason(reason)
                    .system_error(if stage == DiagnosticStage::OsOutcome {
                        system_error
                    } else {
                        None
                    }),
                );
            }
        }
    }
}
