//! Diagnostic logging toggle, status, and export receipt state machine.
use super::{
    export_tx::{ExportTx, PickedOutcome, WriteOutcome},
    *,
};

impl Core {
    pub fn set_diagnostic_logging_enabled(&self, enabled: bool) -> bool {
        let op_id = self.diagnostics.next_op_id();
        if self.diagnostics.is_enabled() {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Started,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
        }
        let ok = self.update_settings_then(
            |s| s.diagnostic_logging_enabled = enabled,
            || self.diagnostics.set_enabled(enabled),
        );
        if ok && enabled {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
        } else if !ok && self.diagnostics.is_enabled() {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(DiagnosticReason::Io)),
            );
        }
        ok
    }

    pub fn diagnostic_status(&self) -> DiagnosticStatus {
        let (started, stopped, export_in_progress, last_export) = self.with(|state| {
            (
                state.access.started,
                state.access.stopped,
                state.exports.pending_diagnostic.is_some(),
                state.exports.last_diagnostic,
            )
        });
        let has_logs = self.diagnostics.has_logs_state().ok();
        let clearing = self.diagnostics.is_clearing();
        let can_use_logs =
            started && !stopped && has_logs != Some(false) && !clearing && !export_in_progress;
        DiagnosticStatus {
            enabled: self.diagnostics.is_enabled(),
            has_logs,
            clearing,
            export_in_progress,
            can_export: can_use_logs,
            can_clear: can_use_logs,
            last_export,
        }
    }

    pub fn export_diagnostic_logs(&self) -> Result<Reply, DiagnosticExportError> {
        if self.diagnostics.is_clearing() {
            return Err(DiagnosticExportError::Busy);
        }
        self.with(|state| {
            if state.access.stopped || !state.access.started {
                return Err(DiagnosticExportError::Unavailable);
            }
            if state.exports.pending_diagnostic.is_some() {
                return Err(DiagnosticExportError::Busy);
            }
            match self.diagnostics.has_logs_state() {
                Ok(true) => {}
                Ok(false) => return Err(DiagnosticExportError::NoLogs),
                Err(err) => return Err(DiagnosticExportError::File(err)),
            }
            let op_id = self.diagnostics.next_op_id();
            state.exports.last_diagnostic = None;
            let (tx, effect) = ExportTx::begin(
                state,
                TokenOwner::DiagnosticExport,
                DiagnosticOp::DiagnosticExport,
                op_id,
                None,
                DIAGNOSTIC_EXPORT_SUGGESTED_NAME.to_owned(),
                vec![DIAGNOSTIC_EXPORT_EXTENSION.to_owned()],
            );
            state.exports.pending_diagnostic = Some(tx);
            self.diagnostics.record(DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::DiagnosticExport,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            ));
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![effect],
                events: Vec::new(),
            })
        })
    }

    pub fn clear_diagnostic_logs(&self) -> Result<(), DiagnosticClearError> {
        self.diagnostics.clear()
    }

    pub(super) fn report_diagnostic_export_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let mut reply = Reply::default();
        let snapshot_tx = self.with(|state| {
            let token = ExportTx::outcome_token(&outcome)?;
            let Some(tx) = state
                .exports
                .pending_diagnostic
                .take_if(|tx| tx.accepts(token, &outcome))
            else {
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                return None;
            };
            self.settle_diagnostic_tx(state, tx, outcome, system_error, &mut reply)
        });
        if let Some((token, op_id, grant)) = snapshot_tx {
            self.finish_diagnostic_snapshot(token, op_id, grant, &mut reply);
        }
        reply
    }

    fn settle_diagnostic_tx(
        &self,
        state: &mut State,
        mut tx: ExportTx,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> Option<(Token, u64, SaveGrant)> {
        match outcome {
            Outcome::SaveFilePicked { .. } => {
                match tx.settle_pick(
                    self,
                    state,
                    DiagnosticStage::SystemPick,
                    outcome,
                    system_error,
                ) {
                    PickedOutcome::Picked(grant) => {
                        let write_token =
                            tx.start_write(state, TokenOwner::DiagnosticExport, &grant);
                        let op_id = tx.op_id;
                        state.exports.pending_diagnostic = Some(tx);
                        Some((write_token, op_id, grant))
                    }
                    PickedOutcome::Cancelled => {
                        state.exports.last_diagnostic = Some(DiagnosticExportOutcome::Cancelled);
                        None
                    }
                    PickedOutcome::Failed(error) => {
                        state.exports.last_diagnostic = Some(DiagnosticExportOutcome::Failed(
                            DiagnosticExportError::File(error),
                        ));
                        None
                    }
                }
            }
            Outcome::NewFileWritten { .. } => {
                state.exports.last_diagnostic = Some(
                    match tx.settle_write(
                        self,
                        state,
                        DiagnosticStage::ExclusiveCreate,
                        outcome,
                        system_error,
                        reply,
                    ) {
                        WriteOutcome::Succeeded => DiagnosticExportOutcome::Succeeded,
                        WriteOutcome::OutcomeUncertain(_) => {
                            DiagnosticExportOutcome::OutcomeUncertain
                        }
                        WriteOutcome::Failed(error) => {
                            DiagnosticExportOutcome::Failed(DiagnosticExportError::File(error))
                        }
                    },
                );
                None
            }
            _ => None,
        }
    }

    fn finish_diagnostic_snapshot(
        &self,
        token: Token,
        op_id: u64,
        grant: SaveGrant,
        reply: &mut Reply,
    ) {
        match self.diagnostics.export_snapshot() {
            Ok(bytes) => {
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::DiagnosticExport,
                    DiagnosticStage::ExclusiveCreate,
                    DiagnosticOutcome::Started,
                    op_id,
                ));
                reply.effects.push(Effect::WriteNewFile {
                    token,
                    grant: grant.token,
                    bytes: Zeroizing::new(bytes),
                });
            }
            Err(err) => {
                let reason = match err {
                    DiagnosticExportError::NoLogs => DiagnosticReason::NoLogs,
                    DiagnosticExportError::Busy => DiagnosticReason::Busy,
                    DiagnosticExportError::Unavailable => DiagnosticReason::Io,
                    DiagnosticExportError::File(fe) => reason_from_file_error(fe),
                };
                self.with(|state| {
                    state.exports.last_diagnostic = Some(DiagnosticExportOutcome::Failed(err));
                    if let Some(tx) = state
                        .exports
                        .pending_diagnostic
                        .take_if(|tx| tx.token == token)
                    {
                        tx.abort_before_write(self, state, grant.token, reason, reply);
                    }
                });
            }
        }
    }
}
