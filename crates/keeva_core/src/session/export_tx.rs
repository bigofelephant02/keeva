//! Shared two-phase save-grant export transaction (`PickSaveFile` -> `WriteNewFile`).
use super::{
    Core, Effect, FileError, Outcome, Reply, SaveGrant, State, SystemErrorDetail, Token, TokenOwner,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticStage, reason_from_file_error,
};

#[derive(Clone, PartialEq, Eq)]
pub(super) enum ExportTxPhase {
    Choosing,
    Writing { grant: String, claimed: bool },
}

pub(super) struct ExportTx {
    pub(super) token: Token,
    pub(super) op_id: u64,
    pub(super) op: DiagnosticOp,
    pub(super) vault_id: Option<String>,
    pub(super) phase: ExportTxPhase,
}

pub(super) enum PickedOutcome {
    Picked(SaveGrant),
    Cancelled,
    Failed(FileError),
}

pub(super) enum WriteOutcome {
    Succeeded,
    OutcomeUncertain(FileError),
    Failed(FileError),
}

impl ExportTx {
    pub(super) fn begin(
        state: &mut State,
        owner: TokenOwner,
        op: DiagnosticOp,
        op_id: u64,
        vault_id: Option<String>,
        suggested_name: String,
        extensions: Vec<String>,
    ) -> (Self, Effect) {
        let token = state.tokens.issue(owner);
        let tx = Self {
            token,
            op_id,
            op,
            vault_id,
            phase: ExportTxPhase::Choosing,
        };
        let effect = Effect::PickSaveFile {
            token,
            suggested_name,
            extensions,
        };
        (tx, effect)
    }

    pub(super) fn outcome_token(outcome: &Outcome) -> Option<Token> {
        match outcome {
            Outcome::SaveFilePicked { token, .. } | Outcome::NewFileWritten { token, .. } => {
                Some(*token)
            }
            _ => None,
        }
    }

    pub(super) fn uses_grant(&self, grant: &str) -> bool {
        matches!(&self.phase, ExportTxPhase::Writing { grant: live, .. } if live == grant)
    }

    pub(super) fn accepts(&self, token: Token, outcome: &Outcome) -> bool {
        self.token == token
            && matches!(
                (&self.phase, outcome),
                (ExportTxPhase::Choosing, Outcome::SaveFilePicked { .. })
                    | (
                        ExportTxPhase::Writing { claimed: true, .. },
                        Outcome::NewFileWritten { .. }
                    )
            )
    }

    pub(super) fn claim(&mut self, token: Token) -> bool {
        if self.token != token {
            return false;
        }
        if let ExportTxPhase::Writing { claimed, .. } = &mut self.phase {
            !std::mem::replace(claimed, true)
        } else {
            false
        }
    }

    pub(super) fn revoke(self, state: &mut State, reply: &mut Reply) {
        state
            .files
            .receipt_diagnostics
            .remember(self.token, self.op, self.op_id, self.vault_id);
        match self.phase {
            ExportTxPhase::Choosing => {
                state.tokens.retire(self.token, TokenOwner::RetiredFile);
            }
            ExportTxPhase::Writing {
                grant,
                claimed: true,
            } => {
                state.files.retired_new_writes.insert(self.token, grant);
                state.tokens.retire(self.token, TokenOwner::RetiredFile);
            }
            ExportTxPhase::Writing {
                grant,
                claimed: false,
            } => {
                state.tokens.remove(self.token);
                reply.effects.push(Effect::DiscardSaveGrant { grant });
            }
        }
    }

    pub(super) fn settle_pick(
        &self,
        core: &Core,
        state: &mut State,
        stage: DiagnosticStage,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> PickedOutcome {
        let Outcome::SaveFilePicked { token, result } = outcome else {
            unreachable!("settle_pick requires SaveFilePicked outcome");
        };
        state.tokens.remove(token);
        match result {
            Ok(Some(grant)) => {
                core.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        self.op,
                        stage,
                        DiagnosticOutcome::Succeeded,
                        self.op_id,
                    )
                    .vault(self.vault_id.clone()),
                );
                PickedOutcome::Picked(grant)
            }
            Ok(None) => {
                core.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        self.op,
                        stage,
                        DiagnosticOutcome::Cancelled,
                        self.op_id,
                    )
                    .vault(self.vault_id.clone()),
                );
                PickedOutcome::Cancelled
            }
            Err(error) => {
                core.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        self.op,
                        stage,
                        DiagnosticOutcome::Failed,
                        self.op_id,
                    )
                    .vault(self.vault_id.clone())
                    .reason(Some(reason_from_file_error(error)))
                    .system_error(system_error),
                );
                PickedOutcome::Failed(error)
            }
        }
    }

    pub(super) fn start_write(
        &mut self,
        state: &mut State,
        owner: TokenOwner,
        grant: &SaveGrant,
    ) -> Token {
        let next = state.tokens.issue(owner);
        self.token = next;
        self.phase = ExportTxPhase::Writing {
            grant: grant.token.clone(),
            claimed: false,
        };
        next
    }

    pub(super) fn abort_before_write(
        &self,
        core: &Core,
        state: &mut State,
        grant: String,
        reason: DiagnosticReason,
        reply: &mut Reply,
    ) {
        if state.tokens.owner(self.token).is_some() {
            state.tokens.remove(self.token);
        }
        core.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                self.op,
                DiagnosticStage::RustDecision,
                DiagnosticOutcome::Failed,
                self.op_id,
            )
            .vault(self.vault_id.clone())
            .reason(Some(reason)),
        );
        reply.effects.push(Effect::DiscardSaveGrant { grant });
    }

    pub(super) fn settle_write(
        self,
        core: &Core,
        state: &mut State,
        stage: DiagnosticStage,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> WriteOutcome {
        let Outcome::NewFileWritten { token, result } = outcome else {
            unreachable!("settle_write requires NewFileWritten outcome");
        };
        state.tokens.remove(token);
        match result {
            Ok(created) => {
                reply.effects.push(Effect::ReleaseReference {
                    reference: created.reference,
                });
                core.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        self.op,
                        stage,
                        DiagnosticOutcome::Succeeded,
                        self.op_id,
                    )
                    .vault(self.vault_id.clone()),
                );
                core.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        self.op,
                        DiagnosticStage::RustDecision,
                        DiagnosticOutcome::Succeeded,
                        self.op_id,
                    )
                    .vault(self.vault_id),
                );
                WriteOutcome::Succeeded
            }
            Err(error) => {
                let uncertain =
                    matches!(error, FileError::OutcomeUncertain | FileError::Unexpected);
                let level = if uncertain {
                    DiagnosticLevel::WARN
                } else {
                    DiagnosticLevel::ERROR
                };
                let outcome_kind = if uncertain {
                    DiagnosticOutcome::Uncertain
                } else {
                    DiagnosticOutcome::Failed
                };
                core.diagnostics.record(
                    DiagnosticEvent::new(level, self.op, stage, outcome_kind, self.op_id)
                        .vault(self.vault_id)
                        .reason(Some(reason_from_file_error(error)))
                        .system_error(system_error),
                );
                if uncertain {
                    WriteOutcome::OutcomeUncertain(error)
                } else {
                    WriteOutcome::Failed(error)
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::CreatedFile;

    #[test]
    fn export_tx_enforces_single_claim_and_preserves_outcome_uncertain() {
        let core = Core::new();
        let (mut tx, effect) = core.with(|state| {
            ExportTx::begin(
                state,
                TokenOwner::AttachmentExport,
                DiagnosticOp::AttachmentExport,
                1,
                None,
                "sample.bin".into(),
                vec![],
            )
        });
        let Effect::PickSaveFile {
            token: pick_token, ..
        } = effect
        else {
            panic!("expected PickSaveFile");
        };
        assert!(!tx.claim(pick_token));
        let grant = SaveGrant {
            token: "tx-grant".into(),
            display_name: None,
            directory: None,
            destination_identity: None,
        };
        let picked = core.with(|state| {
            tx.settle_pick(
                &core,
                state,
                DiagnosticStage::OsOutcome,
                Outcome::SaveFilePicked {
                    token: pick_token,
                    result: Ok(Some(grant.clone())),
                },
                None,
            )
        });
        assert!(matches!(picked, PickedOutcome::Picked(_)));

        let write_token =
            core.with(|state| tx.start_write(state, TokenOwner::AttachmentExport, &grant));
        assert!(tx.uses_grant("tx-grant"));
        assert!(tx.claim(write_token));
        assert!(!tx.claim(write_token));

        let mut reply = Reply::default();
        let write_outcome = core.with(|state| {
            tx.settle_write(
                &core,
                state,
                DiagnosticStage::OsOutcome,
                Outcome::NewFileWritten {
                    token: write_token,
                    result: Err(FileError::Unexpected),
                },
                None,
                &mut reply,
            )
        });
        assert!(matches!(
            write_outcome,
            WriteOutcome::OutcomeUncertain(FileError::Unexpected)
        ));
        assert!(core.with(|state| state.tokens.owner(write_token).is_none()));
    }

    #[test]
    fn export_tx_revoke_discards_unclaimed_grant_and_retires_claimed_write() {
        let core = Core::new();
        let grant = SaveGrant {
            token: "unclaimed-grant".into(),
            display_name: Some("diag.jsonl".into()),
            directory: None,
            destination_identity: None,
        };
        let (mut unclaimed, _) = core.with(|state| {
            ExportTx::begin(
                state,
                TokenOwner::DiagnosticExport,
                DiagnosticOp::DiagnosticExport,
                2,
                None,
                "diag.jsonl".into(),
                vec!["jsonl".into()],
            )
        });
        let t1 =
            core.with(|state| unclaimed.start_write(state, TokenOwner::DiagnosticExport, &grant));
        let mut reply = Reply::default();
        core.with(|state| unclaimed.revoke(state, &mut reply));
        assert_eq!(
            reply.effects,
            vec![Effect::DiscardSaveGrant {
                grant: "unclaimed-grant".into(),
            }]
        );
        assert!(core.with(|state| state.tokens.owner(t1).is_none()));

        let (mut claimed, _) = core.with(|state| {
            ExportTx::begin(
                state,
                TokenOwner::DiagnosticExport,
                DiagnosticOp::DiagnosticExport,
                3,
                None,
                "diag.jsonl".into(),
                vec!["jsonl".into()],
            )
        });
        let grant2 = SaveGrant {
            token: "claimed-grant".into(),
            display_name: Some("diag.jsonl".into()),
            directory: None,
            destination_identity: None,
        };
        let t2 =
            core.with(|state| claimed.start_write(state, TokenOwner::DiagnosticExport, &grant2));
        assert!(claimed.claim(t2));
        let mut revoke_reply = Reply::default();
        core.with(|state| claimed.revoke(state, &mut revoke_reply));
        assert!(revoke_reply.effects.is_empty());
        assert!(core.with(|state| {
            state.tokens.owner(t2) == Some(TokenOwner::RetiredFile)
                && state.files.retired_new_writes.get(&t2).map(String::as_str)
                    == Some("claimed-grant")
        }));

        // Late NewFileWritten releases reference and clears retired_new_writes.
        let mut late_reply = Reply::default();
        core.with(|state| {
            core.release_late_file_receipt(
                state,
                t2,
                Outcome::NewFileWritten {
                    token: t2,
                    result: Ok(CreatedFile {
                        reference: "late-ref".into(),
                        display_name: None,
                        directory: None,
                        identity: None,
                    }),
                },
                None,
                &mut late_reply,
            );
        });
        assert_eq!(
            late_reply.effects,
            vec![Effect::ReleaseReference {
                reference: "late-ref".into(),
            }]
        );
    }
}
