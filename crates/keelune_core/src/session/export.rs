//! Attachment export shares the exclusive save-grant flow and checks the active snapshot.
use super::{
    Core, Effect, Event, OpenError, Outcome, Reply, State, Token, Unlocked, workspace::unlocked,
    workspace_media::resolve_attachment,
};
use zeroize::Zeroizing;

pub(super) struct PendingExport {
    token: Token,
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

impl Unlocked {
    pub(super) fn discard_export(&mut self, reply: &mut Reply) {
        if let Some(PendingExport {
            phase:
                Phase::Writing {
                    grant,
                    claimed: false,
                },
            ..
        }) = self.pending_export.take()
        {
            reply.effects.push(Effect::DiscardSaveGrant { grant });
        }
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
            let vault = state.unlocked.as_mut().ok_or(OpenError::StaleSession)?;
            vault.pending_export = Some(PendingExport {
                token,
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

    pub(super) fn report_export_receipt(&self, outcome: Outcome) -> Reply {
        let mut reply = Reply::default();
        self.with(|state| {
            let Some(vault) = state.unlocked.as_mut() else {
                return;
            };
            match outcome {
                Outcome::SaveFilePicked { token, result } => {
                    let Some(mut export) = vault
                        .pending_export
                        .take_if(|e| e.token == token && matches!(e.phase, Phase::Choosing))
                    else {
                        if let Ok(Some(grant)) = result
                            && !vault
                                .pending_export
                                .as_ref()
                                .is_some_and(|e| e.uses_grant(&grant.token))
                        {
                            reply
                                .effects
                                .push(Effect::DiscardSaveGrant { grant: grant.token });
                        }
                        return;
                    };
                    match result {
                        Ok(Some(grant)) => match export.bytes(vault) {
                            Ok(bytes) => {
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
                            Err(_) => reply
                                .effects
                                .push(Effect::DiscardSaveGrant { grant: grant.token }),
                        },
                        Ok(None) => {}
                        Err(error) => reply.events.push(Event::AttachmentExportFailed(error)),
                    }
                }
                Outcome::NewFileWritten { token, result } => {
                    let matched = vault
                        .pending_export
                        .take_if(|e| {
                            e.token == token
                                && matches!(e.phase, Phase::Writing { claimed: true, .. })
                        })
                        .is_some();
                    match result {
                        Ok(created) => {
                            reply.effects.push(Effect::ReleaseReference {
                                reference: created.reference,
                            });
                            if matched {
                                reply.events.push(Event::AttachmentExported);
                            }
                        }
                        Err(error) if matched => {
                            reply.events.push(Event::AttachmentExportFailed(error))
                        }
                        Err(_) => {}
                    }
                }
                _ => {}
            }
        });
        reply
    }
}
