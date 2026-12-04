//! Attachment export shares the exclusive save-grant flow and checks the active snapshot.
use super::{
    Core, Effect, Event, OpenError, Outcome, Reply, State, SystemErrorDetail, Token, Unlocked,
    workspace::unlocked, workspace_media::resolve_attachment,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticStage,
    reason_from_file_error, reason_from_open_error,
};
use zeroize::Zeroizing;

pub(super) struct PendingExport {
    token: Token,
    op_id: u64,
    vault_id: Option<String>,
    session: String,
    entry: String,
    version: Option<String>,
    attachment: String,
    phase: Phase,
}

enum Phase {
    Choosing,
    Writing { grant: String, claimed: bool },
}

impl PendingExport {
    pub(super) fn receipt_token(&self) -> Token {
        self.token
    }

    pub(super) fn uses_grant(&self, grant: &str) -> bool {
        matches!(&self.phase, Phase::Writing { grant: live, .. } if live == grant)
    }

    pub(super) fn revoke(self, state: &mut State, reply: &mut Reply) {
        state.receipt_diagnostics.remember(
            self.token,
            DiagnosticOp::AttachmentExport,
            self.op_id,
            self.vault_id,
        );
        if let Phase::Writing { grant, claimed } = self.phase {
            if claimed {
                state.retired_new_writes.insert(self.token, grant);
            } else {
                reply.effects.push(Effect::DiscardSaveGrant { grant });
            }
        }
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

fn suggested_name(name: &str) -> String {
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
        "附件".into()
    } else {
        text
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
        if export.token != token || export.bytes(vault).is_err() {
            return false;
        }
        match vault
            .pending_export
            .as_mut()
            .map(|export| &mut export.phase)
        {
            Some(Phase::Writing { claimed, .. }) if !*claimed => {
                *claimed = true;
                true
            }
            _ => false,
        }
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
            let suggested_name = suggested_name(&source.name);
            let token = state.token();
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
            let vault = state.unlocked.as_mut().ok_or(OpenError::StaleSession)?;
            vault.pending_export = Some(PendingExport {
                token,
                op_id,
                vault_id,
                session: session.into(),
                entry: entry.into(),
                version: version.map(str::to_owned),
                attachment: attachment.into(),
                phase: Phase::Choosing,
            });
            Ok(Reply {
                effects: vec![Effect::PickSaveFile {
                    token,
                    suggested_name,
                    extensions: vec![],
                }],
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
            let token = match &outcome {
                Outcome::SaveFilePicked { token, .. } | Outcome::NewFileWritten { token, .. } => {
                    *token
                }
                _ => return,
            };
            let pending = state.unlocked.as_mut().and_then(|vault| {
                vault.pending_export.take_if(|export| {
                    export.token == token
                        && matches!(
                            (&export.phase, &outcome),
                            (Phase::Choosing, Outcome::SaveFilePicked { .. })
                                | (
                                    Phase::Writing { claimed: true, .. },
                                    Outcome::NewFileWritten { .. }
                                )
                        )
                })
            });
            let Some(mut export) = pending else {
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                return;
            };
            let op_id = export.op_id;
            let vault_id = export.vault_id.clone();
            match outcome {
                Outcome::SaveFilePicked { result, .. } => {
                    let vault = state.unlocked.as_ref().expect("active export");
                    match result {
                        Ok(Some(grant)) => match export.bytes(vault) {
                            Ok(bytes) => {
                                self.diagnostics.record(
                                    DiagnosticEvent::new(
                                        DiagnosticLevel::INFO,
                                        DiagnosticOp::AttachmentExport,
                                        DiagnosticStage::OsOutcome,
                                        DiagnosticOutcome::Succeeded,
                                        op_id,
                                    )
                                    .vault(vault_id.clone()),
                                );
                                self.diagnostics.record(
                                    DiagnosticEvent::new(
                                        DiagnosticLevel::INFO,
                                        DiagnosticOp::AttachmentExport,
                                        DiagnosticStage::RustDecision,
                                        DiagnosticOutcome::Started,
                                        op_id,
                                    )
                                    .vault(vault_id),
                                );
                                let payload = Zeroizing::new(bytes.to_vec());
                                let next = state.token();
                                let vault = state.unlocked.as_mut().expect("active vault");
                                export.token = next;
                                export.phase = Phase::Writing {
                                    grant: grant.token.clone(),
                                    claimed: false,
                                };
                                vault.pending_export = Some(export);
                                reply.effects.push(Effect::WriteNewFile {
                                    token: next,
                                    grant: grant.token,
                                    bytes: payload,
                                });
                            }
                            Err(err) => {
                                self.diagnostics.record(
                                    DiagnosticEvent::new(
                                        DiagnosticLevel::WARN,
                                        DiagnosticOp::AttachmentExport,
                                        DiagnosticStage::RustDecision,
                                        DiagnosticOutcome::Failed,
                                        op_id,
                                    )
                                    .vault(vault_id)
                                    .reason(Some(reason_from_open_error(err))),
                                );
                                reply
                                    .effects
                                    .push(Effect::DiscardSaveGrant { grant: grant.token });
                            }
                        },
                        Ok(None) => {
                            self.diagnostics.record(
                                DiagnosticEvent::new(
                                    DiagnosticLevel::INFO,
                                    DiagnosticOp::AttachmentExport,
                                    DiagnosticStage::OsOutcome,
                                    DiagnosticOutcome::Cancelled,
                                    op_id,
                                )
                                .vault(vault_id),
                            );
                        }
                        Err(error) => {
                            self.diagnostics.record(
                                DiagnosticEvent::new(
                                    DiagnosticLevel::ERROR,
                                    DiagnosticOp::AttachmentExport,
                                    DiagnosticStage::OsOutcome,
                                    DiagnosticOutcome::Failed,
                                    op_id,
                                )
                                .vault(vault_id)
                                .reason(Some(reason_from_file_error(error)))
                                .system_error(system_error),
                            );
                            reply.events.push(Event::AttachmentExportFailed(error));
                        }
                    }
                }
                Outcome::NewFileWritten { result, .. } => match result {
                    Ok(created) => {
                        reply.effects.push(Effect::ReleaseReference {
                            reference: created.reference,
                        });
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::AttachmentExport,
                                DiagnosticStage::OsOutcome,
                                DiagnosticOutcome::Succeeded,
                                op_id,
                            )
                            .vault(vault_id.clone()),
                        );
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::AttachmentExport,
                                DiagnosticStage::RustDecision,
                                DiagnosticOutcome::Succeeded,
                                op_id,
                            )
                            .vault(vault_id),
                        );
                        reply.events.push(Event::AttachmentExported);
                    }
                    Err(error) => {
                        let level = if error == crate::FileError::OutcomeUncertain {
                            DiagnosticLevel::WARN
                        } else {
                            DiagnosticLevel::ERROR
                        };
                        let outcome_kind = if error == crate::FileError::OutcomeUncertain {
                            DiagnosticOutcome::Uncertain
                        } else {
                            DiagnosticOutcome::Failed
                        };
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                level,
                                DiagnosticOp::AttachmentExport,
                                DiagnosticStage::OsOutcome,
                                outcome_kind,
                                op_id,
                            )
                            .vault(vault_id.clone())
                            .reason(Some(reason_from_file_error(error)))
                            .system_error(system_error),
                        );
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                level,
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
                },
                _ => {}
            }
        });
        reply
    }
}
