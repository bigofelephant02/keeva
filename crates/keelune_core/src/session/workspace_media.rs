//! Read-only version and attachment access scoped to the unlocked KDBX snapshot.
mod write;
pub(super) use write::Deletion;

use super::workspace::{FIELD_REVEAL_MS, entry_ref, unlocked};
use super::{Core, OpenError, Reply, Unlocked};
use crate::view::{EntryDetail, entry_detail, field_text};
use keepass::db::EntryRef;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

const MAX_TEXT_PREVIEW_BYTES: usize = 256 * 1024;

pub struct HistoryVersion {
    pub id: String,
    pub modified_at: Option<i64>,
    pub attachment_count: u64,
}

pub struct AttachmentView {
    pub id: String,
    pub name: String,
    pub size: u64,
    pub previewable: bool,
}

fn version_scope(vault: &Unlocked, entry_id: &str) -> String {
    format!("{entry_id}@{}:", vault.snapshot)
}

fn version_ref<'a>(
    vault: &'a Unlocked,
    entry_id: &str,
    version_id: &str,
) -> Result<EntryRef<'a>, OpenError> {
    resolve_version(vault, entry_id, version_id).map(|(_, entry)| entry)
}

fn resolve_version<'a>(
    vault: &'a Unlocked,
    entry_id: &str,
    version_id: &str,
) -> Result<(usize, EntryRef<'a>), OpenError> {
    let entry = entry_ref(vault, entry_id)?;
    let index: usize = version_id
        .strip_prefix(&version_scope(vault, entry_id))
        .ok_or(OpenError::NoSuchItem)?
        .parse()
        .map_err(|_| OpenError::NoSuchItem)?;
    let selected = entry.historical(index).ok_or(OpenError::NoSuchItem)?;
    Ok((index, selected))
}

fn attachment_source(vault: &Unlocked, entry_id: &str, version_id: Option<&str>) -> String {
    match version_id {
        Some(id) => id.to_owned(),
        None => format!("{}current", version_scope(vault, entry_id)),
    }
}

fn attachment_name_key(name: &str) -> String {
    hex::encode(Sha256::digest(name.as_bytes()))
}

fn text_preview<'a>(name: &str, bytes: &'a [u8]) -> Option<&'a str> {
    if bytes.len() > MAX_TEXT_PREVIEW_BYTES {
        return None;
    }
    let ext = name.rsplit_once('.')?.1.to_ascii_lowercase();
    if !matches!(
        ext.as_str(),
        "txt" | "md" | "csv" | "json" | "xml" | "yaml" | "yml" | "ini" | "conf" | "log"
    ) {
        return None;
    }
    let text = std::str::from_utf8(bytes).ok()?;
    (!text.contains('\0')).then_some(text)
}

/// Access only while holding the state guard. Export must re-resolve this reference
/// at the publication boundary after the system picker returns.
pub(super) struct ResolvedAttachment<'a> {
    pub name: String,
    pub bytes: &'a [u8],
}

pub(super) fn resolve_attachment<'a>(
    vault: &'a Unlocked,
    entry_id: &str,
    version_id: Option<&str>,
    attachment_id: &str,
) -> Result<ResolvedAttachment<'a>, OpenError> {
    let entry = match version_id {
        Some(version_id) => version_ref(vault, entry_id, version_id)?,
        None => entry_ref(vault, entry_id)?,
    };
    let (source, key) = attachment_id
        .rsplit_once('/')
        .ok_or(OpenError::NoSuchItem)?;
    if source != attachment_source(vault, entry_id, version_id) {
        return Err(OpenError::NoSuchItem);
    }
    let (index, name_key) = key.split_once(':').ok_or(OpenError::NoSuchItem)?;
    let index = index.parse::<usize>().map_err(|_| OpenError::NoSuchItem)?;
    let name = entry
        .attachments_named()
        .find_map(|(name, attachment)| {
            (attachment.id().id() == index && attachment_name_key(name) == name_key).then_some(name)
        })
        .ok_or(OpenError::NoSuchItem)?;
    let bytes = entry
        .attachment_data_by_name(name)
        .ok_or(OpenError::NoSuchItem)?
        .get()
        .as_slice();
    Ok(ResolvedAttachment {
        name: name.to_owned(),
        bytes,
    })
}

impl Core {
    pub fn workspace_history(
        &self,
        session: &str,
        entry_id: &str,
    ) -> Result<Vec<HistoryVersion>, OpenError> {
        self.with(|state| {
            let vault = unlocked(state, session)?;
            let entry = entry_ref(vault, entry_id)?;
            let scope = version_scope(vault, entry_id);
            let mut versions: Vec<_> = entry
                .history
                .iter()
                .flat_map(|history| history.get_entries().iter().enumerate().rev())
                .map(|(index, old)| HistoryVersion {
                    id: format!("{scope}{index}"),
                    modified_at: old.times.last_modification.map(|t| t.and_utc().timestamp()),
                    attachment_count: old.historical_attachment_count(),
                })
                .collect();
            versions.sort_by_key(|item| std::cmp::Reverse(item.modified_at));
            Ok(versions)
        })
    }

    pub fn workspace_history_entry(
        &self,
        session: &str,
        entry_id: &str,
        version_id: &str,
    ) -> Result<EntryDetail, OpenError> {
        self.with(|state| {
            let vault = unlocked(state, session)?;
            let mut detail = entry_detail(&version_ref(vault, entry_id, version_id)?);
            detail.id = version_id.to_owned();
            Ok(detail)
        })
    }

    pub fn workspace_history_reveal(
        &self,
        session: &str,
        entry_id: &str,
        version_id: &str,
        key: &str,
        now_ms: i64,
    ) -> Result<(Zeroizing<String>, i64), OpenError> {
        self.with(|state| {
            let vault = unlocked(state, session)?;
            let value = field_text(&version_ref(vault, entry_id, version_id)?, key)?;
            Ok((value, now_ms.saturating_add(FIELD_REVEAL_MS)))
        })
    }

    pub fn workspace_history_copy(
        &self,
        session: &str,
        entry_id: &str,
        version_id: &str,
        key: &str,
    ) -> Result<Reply, OpenError> {
        self.with(|state| {
            let vault = unlocked(state, session)?;
            let value = field_text(&version_ref(vault, entry_id, version_id)?, key)?;
            state.copy_text(value)
        })
    }

    pub fn workspace_attachments(
        &self,
        session: &str,
        entry_id: &str,
        version_id: Option<&str>,
    ) -> Result<Vec<AttachmentView>, OpenError> {
        self.with(|state| {
            let vault = unlocked(state, session)?;
            let entry = match version_id {
                Some(version_id) => version_ref(vault, entry_id, version_id)?,
                None => entry_ref(vault, entry_id)?,
            };
            let source = attachment_source(vault, entry_id, version_id);
            let mut attachments: Vec<_> = entry
                .attachments_named()
                .map(|(name, attachment)| {
                    let bytes = attachment.data.get();
                    AttachmentView {
                        id: format!(
                            "{source}/{}:{}",
                            attachment.id().id(),
                            attachment_name_key(name)
                        ),
                        name: name.to_owned(),
                        size: bytes.len() as u64,
                        previewable: version_id.is_none() && text_preview(name, bytes).is_some(),
                    }
                })
                .collect();
            attachments.sort_by(|left, right| left.name.cmp(&right.name));
            Ok(attachments)
        })
    }

    pub fn workspace_attachment_preview(
        &self,
        session: &str,
        entry_id: &str,
        attachment_id: &str,
    ) -> Result<Option<Zeroizing<String>>, OpenError> {
        self.with(|state| {
            let vault = unlocked(state, session)?;
            let attachment = resolve_attachment(vault, entry_id, None, attachment_id)?;
            Ok(text_preview(&attachment.name, attachment.bytes)
                .map(|text| Zeroizing::new(text.to_owned())))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{
        Effect,
        tests::{PASSWORD, unlock_fixture},
    };
    use keepass::{
        Database, DatabaseKey,
        config::KdfConfig,
        db::{EntryId, Times, Value, fields},
    };

    fn fixture() -> (Core, String, String, String, EntryId) {
        let mut db = Database::new();
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let entry_id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::PASSWORD, "synthetic-historical");
            entry.set_unprotected("otp", "synthetic-seed");
            entry.times.last_modification = Some(Times::epoch());
            entry.add_attachment("same.TXT", Value::unprotected(b"older".to_vec()));
            entry.id()
        };
        {
            let mut entry = db.entry_mut(entry_id).unwrap();
            let mut previous = (*entry).clone();
            previous.history = None;
            entry.history.get_or_insert_default().append_entry(previous);
            entry.set_unprotected(fields::PASSWORD, "newer-synthetic-history");
            entry.times.last_modification = Some(Times::now());
            let mut previous = (*entry).clone();
            previous.history = None;
            entry.history.get_or_insert_default().append_entry(previous);
            entry.set_protected(fields::PASSWORD, "synthetic-current");
            entry.add_attachment("invalid.txt", Value::unprotected(vec![0xFF]));
            entry.add_attachment(
                "binary.bin",
                Value::unprotected(b"synthetic-binary".to_vec()),
            );
        }
        assert!(db.edit_entry_attachments_without_history(
            entry_id,
            &["same.TXT"],
            &[("same.TXT", b"current")]
        ));
        let other_id = db.root_mut().add_entry().id();
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
            .unwrap();
        let core = Core::new();
        let dir = crate::recent::tests::temp_dir();
        core.start(dir.clone());
        unlock_fixture(&core, &dir, &bytes, PASSWORD, 0);
        std::fs::remove_dir_all(dir).unwrap();
        let session = core.workspace_start(0).unwrap().session;
        let entry = format!("{session}/{}", entry_id.uuid());
        let other = format!("{session}/{}", other_id.uuid());
        (core, session, entry, other, entry_id)
    }

    #[test]
    fn historical_values_are_explicit_masked_and_revoked_on_lock() {
        let (core, session, entry, other, _) = fixture();
        let versions = core.workspace_history(&session, &entry).unwrap();
        assert_eq!(versions.len(), 2);
        assert!(versions[0].modified_at > versions[1].modified_at);
        assert_eq!(versions[1].attachment_count, 1);
        let version = &versions[1].id;
        assert!(
            core.workspace_history_entry(&session, &other, version)
                .is_err()
        );
        let detail = core
            .workspace_history_entry(&session, &entry, version)
            .unwrap();
        assert!(
            detail
                .fields
                .iter()
                .any(|f| f.key == fields::PASSWORD && f.protected && f.value.is_none())
        );
        assert!(!detail.fields.iter().any(|f| f.key == "otp"));
        assert!(
            core.workspace_history_reveal(&session, &entry, version, "otp", 0)
                .is_err()
        );
        assert!(
            core.workspace_history_copy(&session, &entry, version, "otp")
                .is_err()
        );
        let (value, expiration) = core
            .workspace_history_reveal(&session, &entry, version, fields::PASSWORD, 42)
            .unwrap();
        assert!(value.as_str() == "synthetic-historical");
        assert_eq!(expiration, 30_042);
        let copy = core
            .workspace_history_copy(&session, &entry, version, fields::PASSWORD)
            .unwrap();
        let [Effect::ClipboardWrite { token }] = copy.effects.as_slice() else {
            panic!("history copy did not request a clipboard write");
        };
        core.lock();
        assert!(core.claim_clipboard(*token).is_none());
        assert!(
            core.workspace_history_entry(&session, &entry, version)
                .is_err()
        );
    }

    #[test]
    fn same_name_attachments_keep_their_distinct_version_and_bytes() {
        let (core, session, entry, _, _) = fixture();
        let versions = core.workspace_history(&session, &entry).unwrap();
        let version = &versions[1].id;
        let old = core
            .workspace_attachments(&session, &entry, Some(version))
            .unwrap();
        let current = core.workspace_attachments(&session, &entry, None).unwrap();
        let same = current.iter().find(|item| item.name == "same.TXT").unwrap();
        assert_ne!(old[0].id, same.id);
        assert_eq!(old[0].size, 5);
        assert_eq!(same.size, 7);
        assert!(same.previewable);
        assert!(!old[0].previewable);
        let preview = core
            .workspace_attachment_preview(&session, &entry, &same.id)
            .unwrap()
            .unwrap();
        assert!(preview.as_str() == "current");
        assert!(
            core.workspace_attachment_preview(&session, &entry, &old[0].id)
                .is_err()
        );
        for item in current.iter().filter(|item| item.id != same.id) {
            assert!(!item.previewable);
            assert!(
                core.workspace_attachment_preview(&session, &entry, &item.id)
                    .unwrap()
                    .is_none()
            );
        }
        core.with(|state| {
            let vault = unlocked(state, &session).unwrap();
            let correct = resolve_attachment(vault, &entry, Some(version), &old[0].id).unwrap();
            assert!(correct.bytes == b"older");
            assert!(resolve_attachment(vault, &entry, Some(version), &same.id).is_err());
            assert!(resolve_attachment(vault, &entry, Some(&versions[0].id), &old[0].id).is_err());
        });
    }

    #[test]
    fn historical_attachment_export_claims_exact_snapshot_before_publication() {
        use crate::{Event, Outcome, OutputError};
        let (core, session, entry, _, _) = fixture();
        let version = &core.workspace_history(&session, &entry).unwrap()[1].id;
        let old = core
            .workspace_attachments(&session, &entry, Some(version))
            .unwrap();
        let request = core
            .workspace_export_attachment(&session, &entry, Some(version), &old[0].id)
            .unwrap();
        let [Effect::PickNewFile { token, name }] = request.effects.as_slice() else {
            panic!("expected a chooser");
        };
        assert_eq!(name, "same.TXT");
        let token = *token;
        assert!(core.claim_export_bytes(token).is_none());
        let chosen = core.report(
            Outcome::NewFilePicked {
                token,
                result: Ok(Some("temporary".into())),
            },
            0,
        );
        assert!(matches!(
            chosen.effects.as_slice(),
            [Effect::StageNewFile { .. }]
        ));
        assert!(
            core.claim_export_bytes(token)
                .is_some_and(|bytes| bytes.as_slice() == b"older")
        );
        assert!(core.claim_export_bytes(token).is_none());
        let staged = core.report(
            Outcome::NewFileStaged {
                token,
                result: Ok(()),
            },
            0,
        );
        assert!(matches!(
            staged.effects.as_slice(),
            [Effect::PublishNewFile { .. }]
        ));
        assert!(core.claim_export_publication(token));
        assert!(!core.claim_export_publication(token));
        let conflict = core.report(
            Outcome::NewFilePublished {
                token,
                result: Err(OutputError::AlreadyExists),
            },
            0,
        );
        assert_eq!(
            conflict.events,
            [Event::AttachmentExportFailed(OutputError::AlreadyExists)]
        );
        assert!(matches!(
            conflict.effects.as_slice(),
            [Effect::DiscardNewFile { .. }]
        ));
    }

    #[test]
    fn lock_discards_selected_and_staged_attachment_output() {
        use crate::Outcome;
        let (core, session, entry, _, _) = fixture();
        let id = &core.workspace_attachments(&session, &entry, None).unwrap()[0].id;
        let started = core
            .workspace_export_attachment(&session, &entry, None, id)
            .unwrap();
        let [Effect::PickNewFile { token, .. }] = started.effects.as_slice() else {
            panic!("expected a chooser");
        };
        let token = *token;
        let chosen = core.report(
            Outcome::NewFilePicked {
                token,
                result: Ok(Some("temporary".into())),
            },
            0,
        );
        assert!(matches!(
            chosen.effects.as_slice(),
            [Effect::StageNewFile { .. }]
        ));
        assert!(core.claim_export_bytes(token).is_some());
        let lock = core.lock();
        assert!(lock.effects.iter().any(|effect| matches!(
            effect, Effect::DiscardNewFile { reference } if reference == "temporary"
        )));
        let staged = core.report(
            Outcome::NewFileStaged {
                token,
                result: Ok(()),
            },
            0,
        );
        assert!(staged.effects.is_empty());
        assert!(!core.claim_export_publication(token));
        let late = core.report(
            Outcome::NewFilePicked {
                token,
                result: Ok(Some("late-selection".into())),
            },
            0,
        );
        assert!(
            matches!(late.effects.as_slice(), [Effect::DiscardNewFile { reference }] if reference == "late-selection")
        );
    }

    #[test]
    fn pruned_history_handle_cannot_target_reused_index() {
        let (core, session, entry, _, entry_id) = fixture();
        let versions = core.workspace_history(&session, &entry).unwrap();
        let older = &versions[1].id;
        core.with(|state| {
            let snapshot = state.token();
            let vault = state.unlocked.as_mut().unwrap();
            assert!(vault.database.remove_entry_history(entry_id, 0));
            vault.snapshot = snapshot;
        });
        assert_eq!(core.workspace_history(&session, &entry).unwrap().len(), 1);
        assert!(
            core.workspace_history_entry(&session, &entry, older)
                .is_err()
        );
    }

    #[test]
    fn text_preview_enforces_size_suffix_utf8_and_nul_boundaries() {
        assert!(text_preview("preview.TXT", &vec![b'x'; MAX_TEXT_PREVIEW_BYTES]).is_some());
        assert!(text_preview("preview.TXT", &vec![b'x'; MAX_TEXT_PREVIEW_BYTES + 1]).is_none());
        assert!(text_preview("preview.txt.zip", b"synthetic").is_none());
        assert!(text_preview("preview.txt", &[0xFF]).is_none());
        assert!(text_preview("preview.txt", b"synthetic\0").is_none());
    }
}
