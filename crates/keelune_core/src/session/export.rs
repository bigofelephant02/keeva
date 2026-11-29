//! Attachment export validates the original snapshot at selection, staging and publication.
use super::{
    Core, Effect, Event, OpenError, OutputError, Reply, State, Token, workspace::unlocked,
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
    Staging { reference: String, claimed: bool },
    Publishing { reference: String, claimed: bool },
}

impl PendingExport {
    fn valid(&self, state: &State) -> bool {
        self.bytes(state).is_ok()
    }

    fn bytes<'a>(&self, state: &'a State) -> Result<&'a [u8], OpenError> {
        let vault = unlocked(state, &self.session)?;
        resolve_attachment(
            vault,
            &self.entry,
            self.version.as_deref(),
            &self.attachment,
        )
        .map(|source| source.bytes)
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
    pub(super) fn discard_export(&mut self, reply: &mut Reply) {
        if let Some(PendingExport {
            phase: Phase::Staging { reference, .. } | Phase::Publishing { reference, .. },
            ..
        }) = self.pending_export.take()
        {
            reply.effects.push(Effect::DiscardNewFile { reference });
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
            if state.pending_export.is_some() {
                return Err(OpenError::Busy);
            }
            let name = suggested_name(&source.name);
            let token = state.token();
            state.pending_export = Some(PendingExport {
                token,
                session: session.into(),
                entry: entry.into(),
                version: version.map(str::to_owned),
                attachment: attachment.into(),
                phase: Phase::Choosing,
            });
            Ok(Reply {
                effects: vec![Effect::PickNewFile { token, name }],
                events: vec![],
            })
        })
    }

    /// The host takes the bytes just before staging, once per in-flight export.
    pub fn claim_export_bytes(&self, token: Token) -> Option<Zeroizing<Vec<u8>>> {
        self.with(|state| {
            let export = state.pending_export.as_ref()?;
            if export.token != token
                || !matches!(export.phase, Phase::Staging { claimed: false, .. })
            {
                return None;
            }
            let bytes = Zeroizing::new(export.bytes(state).ok()?.to_vec());
            if let Phase::Staging { claimed, .. } = &mut state.pending_export.as_mut()?.phase {
                *claimed = true;
            }
            Some(bytes)
        })
    }

    /// A granted final publication must use this same prepared reference.
    pub fn claim_export_publication(&self, token: Token) -> bool {
        self.with(|state| {
            let Some(export) = state.pending_export.as_ref() else {
                return false;
            };
            if export.token != token || !export.valid(state) {
                return false;
            }
            match state
                .pending_export
                .as_mut()
                .map(|export| &mut export.phase)
            {
                Some(Phase::Publishing { claimed, .. }) if !*claimed => {
                    *claimed = true;
                    true
                }
                _ => false,
            }
        })
    }

    pub(super) fn export_picked(
        &self,
        token: Token,
        result: Result<Option<String>, OutputError>,
        reply: &mut Reply,
    ) {
        self.with(|state| {
            let current = state.pending_export.as_ref().is_some_and(|export| {
                export.token == token && matches!(export.phase, Phase::Choosing)
            });
            if !current {
                if let Ok(Some(reference)) = result {
                    let is_active = state.pending_export.as_ref().is_some_and(|export| {
                        matches!(
                            &export.phase,
                            Phase::Staging { reference: active, .. }
                                | Phase::Publishing { reference: active, .. }
                                if active == &reference
                        )
                    });
                    if !is_active {
                        reply.effects.push(Effect::DiscardNewFile { reference });
                    }
                }
                return;
            }
            let Some(mut export) = state.pending_export.take() else {
                return;
            };
            match result {
                Ok(Some(reference)) if export.valid(state) => {
                    reply.effects.push(Effect::StageNewFile {
                        token,
                        reference: reference.clone(),
                    });
                    export.phase = Phase::Staging {
                        reference,
                        claimed: false,
                    };
                    state.pending_export = Some(export);
                }
                Ok(Some(reference)) => reply.effects.push(Effect::DiscardNewFile { reference }),
                Ok(None) => {}
                Err(error) => reply.events.push(Event::AttachmentExportFailed(error)),
            }
        });
    }

    pub(super) fn export_staged(
        &self,
        token: Token,
        result: Result<(), OutputError>,
        reply: &mut Reply,
    ) {
        self.with(|state| {
            let Some(export) = state.pending_export.as_ref() else {
                return;
            };
            let Phase::Staging { reference, claimed } = &export.phase else {
                return;
            };
            if export.token != token || !claimed {
                return;
            }
            if !export.valid(state) {
                state.discard_export(reply);
                return;
            }
            match result {
                Ok(()) => {
                    let reference = reference.clone();
                    reply.effects.push(Effect::PublishNewFile {
                        token,
                        reference: reference.clone(),
                    });
                    if let Some(export) = &mut state.pending_export {
                        export.phase = Phase::Publishing {
                            reference,
                            claimed: false,
                        };
                    }
                }
                Err(error) => {
                    state.discard_export(reply);
                    reply.events.push(Event::AttachmentExportFailed(error));
                }
            }
        });
    }

    pub(super) fn export_published(
        &self,
        token: Token,
        result: Result<(), OutputError>,
        reply: &mut Reply,
    ) {
        self.with(|state| {
            if state.pending_export.as_ref().is_some_and(|export| {
                export.token == token
                    && matches!(export.phase, Phase::Publishing { claimed: true, .. })
            }) {
                state.discard_export(reply);
                reply.events.push(match result {
                    Ok(()) => Event::AttachmentExported,
                    Err(error) => Event::AttachmentExportFailed(error),
                });
            }
        });
    }
}
