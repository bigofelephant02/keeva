//! Attachment export shares the exclusive save-grant flow and checks the active snapshot.
use super::{
    Core, Effect, Event, FileError, OpenError, Outcome, Reply, State, SystemErrorDetail, Token,
    TokenOwner, Unlocked,
    export_tx::{ExportTx, PickedOutcome, WriteOutcome},
    workspace::unlocked,
    workspace_media::resolve_attachment,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticStage,
    reason_from_file_error, reason_from_open_error,
};
use zeroize::Zeroizing;

pub(super) struct PendingExport {
    tx: ExportTx,
    session: String,
    entry: String,
    version: Option<String>,
    attachment: String,
}

impl PendingExport {
    pub(super) fn uses_grant(&self, grant: &str) -> bool {
        self.tx.uses_grant(grant)
    }

    pub(super) fn revoke(self, state: &mut State, reply: &mut Reply) {
        self.tx.revoke(state, reply);
    }

    fn bytes<'a>(&self, vault: &'a Unlocked) -> Result<&'a [u8], OpenError> {
        if vault.workspace != self.session {
            return Err(OpenError::StaleSession);
        }
        resolve_attachment(
            vault,
            &self.entry,
            self.version.as_deref(),
            &self.attachment,
        )
        .map(|s| s.bytes)
    }
}

pub(super) fn suggested_name(name: &str) -> Option<String> {
    let leaf = name.rsplit(['/', '\\']).next().unwrap_or("").trim();
    let mut budget = 200;
    let text: String = leaf
        .chars()
        .filter(|c| !c.is_control())
        .take_while(|c| {
            if c.len_utf8() > budget {
                return false;
            }
            budget -= c.len_utf8();
            true
        })
        .collect();
    if text.is_empty() || text == "." || text == ".." {
        None
    } else {
        Some(text)
    }
}

impl State {
    pub(super) fn claim_export_effect(&mut self, token: Token) -> bool {
        let Some(vault) = self.unlocked.as_mut() else {
            return false;
        };
        let Some(export) = vault.pending_export.as_ref() else {
            return false;
        };
        if export.tx.token != token || export.bytes(vault).is_err() {
            return false;
        }
        vault
            .pending_export
            .as_mut()
            .is_some_and(|export| export.tx.claim(token))
    }
}

impl Core {
    pub fn workspace_export_attachment(
        &self,
        session: &str,
        entry: &str,
        version: Option<&str>,
        attachment: &str,
    ) -> Result<Reply, OpenError> {
        self.with(|state| {
            let vault = unlocked(state, session)?;
            let source = resolve_attachment(vault, entry, version, attachment)?;
            if vault.pending_export.is_some() {
                return Err(OpenError::Busy);
            }
            // B3b/B4 integration: migrate Effect::PickSaveFile.suggested_name to Option<String>.
            let suggested_name = suggested_name(&source.name).unwrap_or_default();
            let op_id = self.diagnostics.next_op_id();
            let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::AttachmentExport,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Started,
                    op_id,
                )
                .vault(vault_id.clone()),
            );
            let (tx, effect) = ExportTx::begin(
                state,
                TokenOwner::AttachmentExport,
                DiagnosticOp::AttachmentExport,
                op_id,
                vault_id,
                suggested_name,
                vec![],
            );
            let vault = state.unlocked.as_mut().ok_or(OpenError::StaleSession)?;
            vault.pending_export = Some(PendingExport {
                tx,
                session: session.into(),
                entry: entry.into(),
                version: version.map(str::to_owned),
                attachment: attachment.into(),
            });
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![effect],
                events: vec![],
            })
        })
    }

    pub(super) fn report_export_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let mut reply = Reply::default();
        self.with(|state| {
            let Some(token) = ExportTx::outcome_token(&outcome) else {
                return;
            };
            let pending = state.unlocked.as_mut().and_then(|vault| {
                vault
                    .pending_export
                    .take_if(|export| export.tx.accepts(token, &outcome))
            });
            let Some(export) = pending else {
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                return;
            };
            match outcome {
                Outcome::SaveFilePicked { .. } => {
                    self.handle_export_pick(state, export, outcome, system_error, &mut reply);
                }
                Outcome::NewFileWritten { .. } => {
                    self.handle_export_write(state, export, outcome, system_error, &mut reply);
                }
                _ => {}
            }
        });
        reply
    }

    fn handle_export_pick(
        &self,
        state: &mut State,
        mut export: PendingExport,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        match export.tx.settle_pick(
            self,
            state,
            DiagnosticStage::OsOutcome,
            outcome,
            system_error,
        ) {
            PickedOutcome::Picked(grant) => {
                let vault = state.unlocked.as_ref().expect("active export");
                match export.bytes(vault) {
                    Ok(bytes) => {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::AttachmentExport,
                                DiagnosticStage::RustDecision,
                                DiagnosticOutcome::Started,
                                export.tx.op_id,
                            )
                            .vault(export.tx.vault_id.clone()),
                        );
                        let payload = Zeroizing::new(bytes.to_vec());
                        let next =
                            export
                                .tx
                                .start_write(state, TokenOwner::AttachmentExport, &grant);
                        let vault = state.unlocked.as_mut().expect("active vault");
                        vault.pending_export = Some(export);
                        reply.effects.push(Effect::WriteNewFile {
                            token: next,
                            grant: grant.token,
                            bytes: payload,
                        });
                    }
                    Err(err) => {
                        export.tx.abort_before_write(
                            self,
                            state,
                            grant.token,
                            reason_from_open_error(err),
                            reply,
                        );
                    }
                }
            }
            PickedOutcome::Cancelled => {}
            PickedOutcome::Failed(error) => {
                reply.events.push(Event::AttachmentExportFailed(error));
            }
        }
    }

    fn handle_export_write(
        &self,
        state: &mut State,
        export: PendingExport,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        let op_id = export.tx.op_id;
        let vault_id = export.tx.vault_id.clone();
        match export.tx.settle_write(
            self,
            state,
            DiagnosticStage::OsOutcome,
            outcome,
            system_error,
            reply,
        ) {
            WriteOutcome::Succeeded => {
                reply.events.push(Event::AttachmentExported);
            }
            WriteOutcome::OutcomeUncertain(raw_error) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::AttachmentExport,
                        DiagnosticStage::RustDecision,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(reason_from_file_error(raw_error))),
                );
                reply
                    .events
                    .push(Event::AttachmentExportFailed(FileError::OutcomeUncertain));
            }
            WriteOutcome::Failed(error) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::AttachmentExport,
                        DiagnosticStage::RustDecision,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(reason_from_file_error(error))),
                );
                reply.events.push(Event::AttachmentExportFailed(error));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn suggested_name_returns_none_instead_of_hardcoded_chinese_fallback() {
        assert_eq!(suggested_name(""), None);
        assert_eq!(suggested_name("."), None);
        assert_eq!(suggested_name(".."), None);
        assert_eq!(suggested_name("/dir/.."), None);
        assert_eq!(suggested_name("   "), None);
        assert_eq!(suggested_name("/tmp/report.txt"), Some("report.txt".into()));
    }
}
