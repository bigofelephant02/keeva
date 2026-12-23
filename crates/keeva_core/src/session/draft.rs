//! One memory-only editing draft per unlocked workspace.
pub(super) mod attachment_picker;
mod attachments;
mod model;
pub(super) mod totp_setup;
pub(super) mod write;

pub use crate::view::{EntryGlyphKind, FieldRole};
pub use attachment_picker::AttachmentPickerStatus;
pub(in crate::session::draft) use attachments::CHUNK_BYTES;
pub use attachments::{Attachment, AttachmentState, slow_save_warning_for_bytes};
pub use model::{
    Change, Field, Form, RemovedField, StandardField, Template, TemplateFieldKind,
    TemplateFieldSpec,
};
pub use totp_setup::{
    DropContext, DropTotpTarget, TotpPreview, TotpSetupError, TotpSetupSource, TotpSetupStatus,
};

use std::{
    collections::{HashSet, VecDeque},
    ops::Deref,
    sync::Arc,
};

use keepass::{
    Database,
    db::{GroupId, fields},
};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use uuid::Uuid;
use zeroize::Zeroizing;

use super::{Core, FileIdentity, Token, Unlocked};
use crate::remote::RemoteVersion;
use attachments::Uploads;
use model::{PasskeyEdit, TotpEdit};

const MAX_DRAFT_BYTES: usize = 1024 * 1024;
// Leave room for the active form and its nearest history steps.
const MAX_PAYLOAD_BYTES: usize = 3 * MAX_DRAFT_BYTES + 4096;
const MAX_HISTORY: usize = 32;

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    StaleSession,
    Busy,
    Unavailable,
    AlreadyOpen,
    NoDraft,
    StaleRevision,
    ConflictingRetry,
    BaseChanged,
    NoSuchEntry,
    NoSuchField,
    FixedFieldName,
    InvalidFieldName,
    InvalidFieldValue,
    InvalidGroup,
    InvalidTag,
    InvalidTotp,
    UnrecognizedTotp,
    InvalidAttachmentName,
    NoSuchAttachment,
    AttachmentReplacementRequired,
    AttachmentUploadActive,
    AttachmentExpired,
    InvalidAttachmentChunk,
    GeneratorCandidateExpired,
    TotpCandidateExpired,
    HistoryUnavailable,
    DuplicateField,
    TitleRequired,
    TemplateForExisting,
    TemplateWouldRemoveFields(Vec<Zeroizing<String>>),
    Limit,
    ProtectionFailed,
}

pub enum Target {
    Existing(String),
    New {
        template: Template,
        group: Option<Uuid>,
    },
}

impl Target {
    /// Resolves raw optional entry/group parameters into a validated draft target.
    pub fn resolve(entry_id: Option<&str>, group_id: Option<&str>) -> Result<Self, Error> {
        match (entry_id, group_id) {
            (Some(id), None) => Ok(Self::Existing(id.to_owned())),
            (None, group) => Ok(Self::New {
                template: Template::Login,
                group: group
                    .map(|id| id.parse().map_err(|_| Error::InvalidGroup))
                    .transpose()?,
            }),
            (Some(_), Some(_)) => Err(Error::InvalidGroup),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SaveOutcome {
    pub entry: String,
    pub group: String,
    pub newly_created: bool,
    pub group_changed: bool,
    pub target_scope: super::workspace::Scope,
    pub clear_search: bool,
    pub remember_scope: bool,
}

impl SaveOutcome {
    /// Computes the post-save workspace navigation scope without UI-side routing rules.
    pub fn resolve(
        entry: String,
        group: String,
        newly_created: bool,
        initial_group: Option<Uuid>,
        current_scope: &super::workspace::Scope,
        entry_visible_in_current: bool,
    ) -> Self {
        let group_changed =
            !newly_created && initial_group.is_some_and(|prior| prior.to_string() != group);
        let (target_scope, clear_search, remember_scope) =
            if matches!(current_scope, super::workspace::Scope::Totp) {
                (
                    super::workspace::Scope::Totp,
                    newly_created && entry_visible_in_current,
                    false,
                )
            } else {
                let open_destination = newly_created || group_changed || !entry_visible_in_current;
                if open_destination {
                    let next = super::workspace::Scope::Group(group.clone());
                    let changed = *current_scope != next;
                    (next, true, changed)
                } else {
                    (current_scope.clone(), false, false)
                }
            };
        Self {
            entry,
            group,
            newly_created,
            group_changed,
            target_scope,
            clear_search,
            remember_scope,
        }
    }
}

/// Only the current authenticated workspace can use a returned revision.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Revision {
    session: String,
    draft: Uuid,
    version: u64,
}

impl Revision {
    /// The original session travels with each reference, including retries.
    pub fn reference(&self) -> String {
        format!("{}/{}/{}", self.session, self.draft, self.version)
    }

    pub fn from_reference(reference: &str) -> Option<Self> {
        let (session, rest) = reference.split_once('/')?;
        let (draft, version) = rest.split_once('/')?;
        Some(Self {
            session: session.into(),
            draft: draft.parse().ok()?,
            version: version.parse().ok()?,
        })
    }

    pub fn draft_id(&self) -> Uuid {
        self.draft
    }

    pub fn session(&self) -> &str {
        &self.session
    }
}

#[derive(Eq, PartialEq)]
pub struct View {
    pub revision: Revision,
    pub entry: Option<Uuid>,
    pub dirty: bool,
    pub form: Form,
    pub supports_totp: bool,
    pub can_undo: bool,
    pub can_redo: bool,
    pub available_standard_fields: Vec<StandardField>,
    pub removed_fields: Vec<RemovedField>,
    pub last_added_field: Option<Zeroizing<String>>,
    // A staged blob may be reachable only through undo or redo.
    retained_attachments: HashSet<Uuid>,
}

#[derive(Clone, Copy, Eq, PartialEq)]
pub enum ViewFieldItem<'a> {
    Active(&'a Field),
    Removed(&'a RemovedField),
}

impl<'a> ViewFieldItem<'a> {
    pub fn name(&self) -> &'a str {
        match self {
            Self::Active(field) => field.name.as_str(),
            Self::Removed(field) => field.name.as_str(),
        }
    }

    pub fn role(&self) -> FieldRole {
        FieldRole::from_name(self.name())
    }

    pub fn is_removed(&self) -> bool {
        matches!(self, Self::Removed(_))
    }

    pub fn is_protected(&self) -> bool {
        match self {
            Self::Active(field) => field.protected,
            Self::Removed(_) => false,
        }
    }

    pub fn is_secret(&self) -> bool {
        match self {
            Self::Active(field) => field.is_secret(),
            Self::Removed(_) => false,
        }
    }

    pub fn template_field_kind(&self, template: Option<Template>) -> Option<TemplateFieldKind> {
        match self {
            Self::Active(field) => field.template_field_kind(template),
            Self::Removed(removed) => removed.template_field_kind(template),
        }
    }
}

impl View {
    /// Returns the session-scoped canonical entry identifier owned by Core.
    pub fn entry_id(&self) -> Option<String> {
        self.entry
            .map(|entry| format!("{}/{entry}", self.revision.session()))
    }

    /// Active and removed fields merged in canonical display order (`Title`..`Url`, `Custom` A-Z, `Notes`).
    pub fn ordered_fields(&self) -> Vec<ViewFieldItem<'_>> {
        let mut items: Vec<_> = self
            .form
            .fields
            .iter()
            .map(ViewFieldItem::Active)
            .chain(self.removed_fields.iter().map(ViewFieldItem::Removed))
            .collect();
        items.sort_by(|a, b| crate::view::compare_field_names(a.name(), b.name()));
        items
    }

    pub fn entry_glyph(&self) -> EntryGlyphKind {
        crate::view::entry_glyph(self.form.template, false, None)
    }

    pub fn tone_slot(&self) -> u8 {
        let id = self.entry.unwrap_or(self.revision.draft).to_string();
        crate::view::entry_tone_slot(&id)
    }
}

/// The file identity comes from the same descriptor as the authenticated bytes.
/// This object belongs only to the unlocked state and is dropped on lock.
pub(super) struct Authenticated {
    identity: FileIdentity,
    remote_version: Option<RemoteVersion>,
    base: [u8; 32],
    key_file: Option<Zeroizing<String>>,
    /// Matched only by exact KDF parameters and composite key. A stale value is a cache miss.
    kdf_key: Option<crate::kdbx::Kdbx4TransformedKey>,
}

impl Authenticated {
    pub(super) fn new(
        identity: FileIdentity,
        remote_version: Option<RemoteVersion>,
        encrypted: &[u8],
        password_digest: &[u8; 32],
        key_file: Option<&str>,
    ) -> Option<Self> {
        if identity.scope.len() > 1024
            || identity.value.len() > 1024
            || (password_digest == &*super::password_digest("") && key_file.is_none())
        {
            return None;
        }
        Some(Self {
            identity,
            remote_version,
            base: Sha256::digest(encrypted).into(),
            key_file: key_file.map(|factor| Zeroizing::new(factor.to_owned())),
            kdf_key: None,
        })
    }

    pub(super) fn with_kdf_key(
        mut self,
        kdf_key: Option<crate::kdbx::Kdbx4TransformedKey>,
    ) -> Self {
        self.kdf_key = kdf_key;
        self
    }

    pub(super) fn kdf_key(&self) -> Option<&crate::kdbx::Kdbx4TransformedKey> {
        self.kdf_key.as_ref()
    }

    pub(super) fn authenticated_source(&self) -> super::save::FileVersion {
        super::save::FileVersion {
            identity: self.identity.clone(),
            digest: self.base,
            remote_version: self.remote_version.clone(),
        }
    }

    pub(super) fn source_version(&self) -> [u8; 32] {
        self.base
    }

    pub(super) fn authorized_source_factor(
        &self,
        identity: &FileIdentity,
        base: &[u8; 32],
    ) -> Result<Option<Zeroizing<String>>, Error> {
        if identity != &self.identity || base != &self.base {
            return Err(Error::BaseChanged);
        }
        Ok(self.key_file.clone())
    }
}

#[derive(Clone)]
struct Binding {
    identity: FileIdentity,
    remote_version: Option<RemoteVersion>,
    base: [u8; 32],
    entry: Option<Uuid>,
    initial_group: Uuid,
    draft: Uuid,
    version: u64,
    dirty: bool,
}

impl Binding {
    fn revision(&self, session: &str) -> Revision {
        Revision {
            session: session.to_owned(),
            draft: self.draft,
            version: self.version,
        }
    }
}

#[derive(Clone, Serialize)]
struct Accepted {
    previous_version: u64,
    operation: u64,
    fingerprint: [u8; 32],
    #[serde(skip)]
    last_added_field: Option<Zeroizing<String>>,
}

#[derive(Clone, Serialize)]
struct Payload {
    initial_form: [u8; 32],
    form: Form,
    totp: TotpEdit,
    passkey: PasskeyEdit,
    history: History,
    accepted: Option<Accepted>,
    /// Encoded bytes of `form` plus `totp` and `passkey`; cached, never serialized.
    #[serde(skip)]
    pair_bytes: usize,
}

impl Payload {
    fn new(form: Form) -> Result<Self, Error> {
        let totp = TotpEdit::Unchanged;
        let passkey = PasskeyEdit::Unchanged;
        let pair_bytes = pair_len(&form, &totp, &passkey)?;
        Ok(Self {
            initial_form: form.fingerprint(&totp, &passkey)?,
            form,
            totp,
            passkey,
            history: History::default(),
            accepted: None,
            pair_bytes,
        })
    }

    fn view(&self, binding: &Binding, session: &str, include_last_added: bool) -> View {
        let retained_attachments = std::iter::once(&self.form)
            .chain(
                self.history
                    .undo
                    .iter()
                    .chain(&self.history.redo)
                    .map(|step| &*step.form),
            )
            .flat_map(|form| form.attachments.iter().filter_map(|item| item.blob))
            .collect();
        let mut form = self.form.clone();
        let supports_totp = form.supports_totp();
        let removed_fields = form.take_removed_fields();
        let last_added_field = include_last_added
            .then(|| {
                self.accepted
                    .as_ref()
                    .and_then(|accepted| accepted.last_added_field.clone())
            })
            .flatten();
        View {
            revision: binding.revision(session),
            entry: binding.entry,
            dirty: binding.dirty,
            supports_totp,
            can_undo: !self.history.undo.is_empty(),
            can_redo: !self.history.redo.is_empty(),
            available_standard_fields: form.available_standard_fields(),
            removed_fields,
            last_added_field,
            form,
            retained_attachments,
        }
    }

    fn snapshot(&self) -> Snapshot {
        Snapshot {
            form: Shared::new(self.form.clone()),
            totp: Shared::new(self.totp.clone()),
            passkey: Shared::new(self.passkey.clone()),
            pair_bytes: self.pair_bytes,
        }
    }

    fn record_edit(
        &mut self,
        before: Snapshot,
        input: Option<InputEdit>,
        session: &str,
    ) -> Result<(), Error> {
        let grouped = input.as_ref().is_some_and(|input| {
            self.history
                .previous_input
                .as_ref()
                .is_some_and(|previous| {
                    previous.session == session
                        && previous.id == input.id
                        && previous.kind == input.kind
                        && previous.field == input.field
                })
        });
        let changed = *before.form != self.form
            || *before.totp != self.totp
            || *before.passkey != self.passkey;
        let mut remember_input = changed || grouped;
        if changed {
            self.pair_bytes = pair_len(&self.form, &self.totp, &self.passkey)?;
            if !grouped {
                self.history.undo.push_back(before);
            } else if self.history.undo.back().is_some_and(|checkpoint| {
                *checkpoint.form == self.form
                    && *checkpoint.totp == self.totp
                    && *checkpoint.passkey == self.passkey
            }) {
                self.history.undo.pop_back();
                remember_input = false;
            }
            self.history.redo.clear();
            if self.history.undo.len() > MAX_HISTORY {
                self.history.undo.pop_front();
            }
        }
        self.history.previous_input = input.filter(|_| remember_input).map(|input| InputGroup {
            session: session.to_owned(),
            kind: input.kind,
            id: input.id,
            field: input.renamed.unwrap_or(input.field),
        });
        Ok(())
    }

    fn step_history(&mut self, undo: bool) -> Result<(), Error> {
        let (from, to) = if undo {
            (&mut self.history.undo, &mut self.history.redo)
        } else {
            (&mut self.history.redo, &mut self.history.undo)
        };
        let snapshot = from.pop_back().ok_or(Error::HistoryUnavailable)?;
        to.push_back(Snapshot {
            form: Shared::new(std::mem::replace(&mut self.form, snapshot.form.take())),
            totp: Shared::new(std::mem::replace(&mut self.totp, snapshot.totp.take())),
            passkey: Shared::new(std::mem::replace(
                &mut self.passkey,
                snapshot.passkey.take(),
            )),
            pair_bytes: std::mem::replace(&mut self.pair_bytes, snapshot.pair_bytes),
        });
        self.history.previous_input = None;
        Ok(())
    }

    fn trim_history(&mut self) -> bool {
        self.history.undo.pop_front().is_some() || self.history.redo.pop_front().is_some()
    }
}

/// Cheaply clonable history entry; clones of a payload share snapshots.
struct Shared<T>(Arc<T>);

impl<T> Shared<T> {
    fn new(value: T) -> Self {
        Self(Arc::new(value))
    }
}

impl<T: Clone> Shared<T> {
    fn take(self) -> T {
        Arc::try_unwrap(self.0).unwrap_or_else(|shared| (*shared).clone())
    }
}

impl<T> Clone for Shared<T> {
    fn clone(&self) -> Self {
        Self(Arc::clone(&self.0))
    }
}

impl<T> Deref for Shared<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.0
    }
}

impl<T: Serialize> Serialize for Shared<T> {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        self.0.serialize(serializer)
    }
}

#[derive(Clone, Serialize)]
struct Snapshot {
    form: Shared<Form>,
    totp: Shared<TotpEdit>,
    passkey: Shared<PasskeyEdit>,
    /// Encoded bytes of `form` plus `totp` and `passkey`; cached, never serialized.
    #[serde(skip)]
    pair_bytes: usize,
}

/// Bytes of the JSON object wrapping a snapshot: `{"form":` `,"totp":` `,"passkey":` `}`.
const SNAPSHOT_FRAME_BYTES: usize = 28;

#[derive(Clone, Default, Serialize)]
struct History {
    undo: VecDeque<Snapshot>,
    redo: VecDeque<Snapshot>,
    previous_input: Option<InputGroup>,
}

#[derive(Clone, Copy, Deserialize, Eq, PartialEq, Serialize)]
enum InputKind {
    Value,
    Name,
}

#[derive(Clone, Serialize)]
struct InputGroup {
    session: String,
    id: u64,
    kind: InputKind,
    field: Zeroizing<String>,
}

struct InputEdit {
    kind: InputKind,
    id: u64,
    field: Zeroizing<String>,
    renamed: Option<Zeroizing<String>>,
}

enum Transition {
    Undo,
    Redo,
    Edit(Option<InputEdit>),
}

impl From<&Change> for Transition {
    fn from(change: &Change) -> Self {
        match change {
            Change::Undo => Self::Undo,
            Change::Redo => Self::Redo,
            Change::SetValue {
                field,
                edit_group: Some(id),
                ..
            } => Self::Edit(Some(InputEdit {
                kind: InputKind::Value,
                id: *id,
                field: Zeroizing::new(field.clone()),
                renamed: None,
            })),
            Change::RenameField {
                field,
                name,
                edit_group: Some(id),
            } => Self::Edit(Some(InputEdit {
                kind: InputKind::Name,
                id: *id,
                field: Zeroizing::new(field.clone()),
                renamed: Some(name.clone()),
            })),
            _ => Self::Edit(None),
        }
    }
}

struct Record {
    binding: Binding,
    payload: Payload,
}

fn encode_bounded(value: &impl Serialize, limit: usize) -> Result<Zeroizing<Vec<u8>>, Error> {
    struct Buffer {
        bytes: Zeroizing<Vec<u8>>,
        overflow: bool,
        limit: usize,
    }
    impl std::io::Write for Buffer {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            if bytes.len() > self.limit.saturating_sub(self.bytes.len()) {
                self.overflow = true;
                return Err(std::io::ErrorKind::FileTooLarge.into());
            }
            // Avoid leaving abandoned plaintext in an allocator's reallocated region.
            if bytes.len() > self.bytes.capacity() - self.bytes.len() {
                let length = self.bytes.len() + bytes.len();
                let capacity = length.next_power_of_two().max(4096);
                let mut next = Zeroizing::new(Vec::with_capacity(capacity));
                next.extend_from_slice(&self.bytes);
                self.bytes = next;
            }
            self.bytes.extend_from_slice(bytes);
            Ok(bytes.len())
        }

        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let mut buffer = Buffer {
        bytes: Zeroizing::new(Vec::new()),
        overflow: false,
        limit,
    };
    serde_json::to_writer(&mut buffer, value).map_err(|_| {
        if buffer.overflow {
            Error::Limit
        } else {
            Error::ProtectionFailed
        }
    })?;
    Ok(buffer.bytes)
}

/// Encoded size without allocating; same limit and errors as `encode_bounded`.
pub(super) fn counted_len(value: &impl Serialize, limit: usize) -> Result<usize, Error> {
    struct Counter {
        length: usize,
        overflow: bool,
        limit: usize,
    }
    impl std::io::Write for Counter {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            if bytes.len() > self.limit.saturating_sub(self.length) {
                self.overflow = true;
                return Err(std::io::ErrorKind::FileTooLarge.into());
            }
            self.length += bytes.len();
            Ok(bytes.len())
        }

        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let mut counter = Counter {
        length: 0,
        overflow: false,
        limit,
    };
    serde_json::to_writer(&mut counter, value).map_err(|_| {
        if counter.overflow {
            Error::Limit
        } else {
            Error::ProtectionFailed
        }
    })?;
    Ok(counter.length)
}

/// Encoded bytes of the form, TOTP edit, and passkey edit.
fn pair_len(form: &Form, totp: &TotpEdit, passkey: &PasskeyEdit) -> Result<usize, Error> {
    let form_bytes = counted_len(form, MAX_DRAFT_BYTES)?;
    let totp_bytes = counted_len(totp, MAX_DRAFT_BYTES)?;
    let passkey_bytes = counted_len(passkey, MAX_DRAFT_BYTES)?;
    // A JSON 3-tuple adds `[`, `,`, `,`, and `]`.
    if form_bytes + totp_bytes + passkey_bytes + 4 > MAX_DRAFT_BYTES {
        return Err(Error::Limit);
    }
    Ok(form_bytes + totp_bytes + passkey_bytes)
}

impl Payload {
    /// Exact `encode_bounded` size, from cached history sizes.
    fn encoded_len(&mut self, limit: usize) -> Result<usize, Error> {
        let undo = std::mem::take(&mut self.history.undo);
        let redo = std::mem::take(&mut self.history.redo);
        let base = counted_len(&*self, limit);
        self.history.undo = undo;
        self.history.redo = redo;
        let mut total = base?;
        for steps in [&self.history.undo, &self.history.redo] {
            let bytes = steps
                .iter()
                .map(|step| step.pair_bytes + SNAPSHOT_FRAME_BYTES)
                .sum::<usize>();
            total += bytes + steps.len().saturating_sub(1);
        }
        Ok(total)
    }
}

fn digest(value: &impl Serialize) -> Result<[u8; 32], Error> {
    Ok(Sha256::digest(&*encode_bounded(value, MAX_DRAFT_BYTES)?).into())
}

/// Owns only this workspace's draft and staged attachments.
#[derive(Default)]
pub(super) struct Store {
    record: Option<Record>,
    uploads: Uploads,
}

impl Store {
    pub(super) fn has_draft(&self) -> bool {
        self.record.is_some()
    }

    pub(super) fn has_dirty(&self) -> bool {
        self.record
            .as_ref()
            .is_some_and(|record| record.binding.dirty)
    }

    pub(super) fn current_revision(&self, session: &str) -> Option<Revision> {
        self.record
            .as_ref()
            .map(|record| record.binding.revision(session))
    }

    pub(super) fn menu_history(&self, session: &str) -> Option<(Revision, bool, bool)> {
        let record = self.record.as_ref()?;
        Some((
            record.binding.revision(session),
            !record.payload.history.undo.is_empty(),
            !record.payload.history.redo.is_empty(),
        ))
    }

    pub(super) fn close_revision(&self, session: &str) -> Option<Revision> {
        self.record
            .as_ref()
            .filter(|record| record.binding.dirty)
            .map(|record| record.binding.revision(session))
    }

    pub(super) fn is_current(
        &self,
        session: &str,
        auth: &Authenticated,
        revision: &Revision,
    ) -> bool {
        self.current_record(session, auth, revision).is_ok()
    }

    pub(super) fn save_origin(&self) -> Option<(bool, Uuid)> {
        self.record
            .as_ref()
            .map(|record| (record.binding.entry.is_none(), record.binding.initial_group))
    }

    pub(super) fn save_source(
        &self,
        session: &str,
        auth: &Authenticated,
        revision: &Revision,
    ) -> Result<(super::save::FileVersion, Uuid), write::CandidateError> {
        let record = self.current_record(session, auth, revision)?;
        if self.uploads.has_pending(revision.draft) {
            return Err(Error::Busy.into());
        }
        if !record.binding.dirty {
            return Err(write::CandidateError::NoChanges);
        }
        if record.payload.form.title_required() {
            return Err(Error::TitleRequired.into());
        }
        Ok((
            auth.authenticated_source(),
            record.binding.entry.unwrap_or(revision.draft),
        ))
    }

    pub(super) fn complete_saved(
        &mut self,
        revision: &Revision,
        identity: &FileIdentity,
        digest: [u8; 32],
        remote_version: Option<&RemoteVersion>,
    ) {
        if self.record.as_ref().is_some_and(|record| {
            let binding = &record.binding;
            binding.draft == revision.draft
                && binding.version == revision.version
                && &binding.identity == identity
                && binding.base == digest
                && binding.remote_version.as_ref() == remote_version
        }) {
            self.clear();
        }
    }

    fn start(unlocked: &mut Unlocked, target: Target) -> Result<View, Error> {
        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        if unlocked.drafts.has_draft() {
            return Err(Error::AlreadyOpen);
        }
        let (entry, form) = match target {
            Target::New { template, group } => {
                let group = group.unwrap_or_else(|| unlocked.database.root().id().uuid());
                if !editable_group(&unlocked.database, group) {
                    return Err(Error::InvalidGroup);
                }
                (None, Form::new(template, group))
            }
            Target::Existing(reference) => {
                let entry = super::workspace::entry_ref(unlocked, &reference).map_err(|error| {
                    if error == super::OpenError::StaleSession {
                        Error::StaleSession
                    } else {
                        Error::NoSuchEntry
                    }
                })?;
                if !editable_group(&unlocked.database, entry.parent().id().uuid()) {
                    return Err(Error::NoSuchEntry);
                }
                (
                    Some(entry.id().uuid()),
                    Form::existing(&entry, MAX_DRAFT_BYTES)?,
                )
            }
        };
        let initial_group = form.group;
        let payload = Payload::new(form)?;
        let binding = Binding {
            identity: auth.identity.clone(),
            remote_version: auth.remote_version.clone(),
            base: auth.base,
            entry,
            initial_group,
            draft: Uuid::new_v4(),
            version: 0,
            dirty: false,
        };
        let view = payload.view(&binding, &unlocked.workspace, false);
        unlocked.totp_setup = None;
        unlocked.drafts.record = Some(Record { binding, payload });
        Ok(view)
    }

    fn resume(&self, unlocked: &Unlocked) -> Result<Option<View>, Error> {
        let Some(record) = &self.record else {
            return Ok(None);
        };
        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        let revision = record.binding.revision(&unlocked.workspace);
        let record = self.current_record(&unlocked.workspace, auth, &revision)?;
        Ok(Some(record.payload.view(
            &record.binding,
            &unlocked.workspace,
            false,
        )))
    }

    fn update(
        unlocked: &mut Unlocked,
        revision: &Revision,
        operation: u64,
        change: Change,
    ) -> Result<View, Error> {
        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        unlocked.drafts.check(&unlocked.workspace, auth, revision)?;
        let known_tags: Vec<String> = if matches!(change, Change::SetTags(_)) {
            super::workspace::known_tags(unlocked).to_vec()
        } else {
            Vec::new()
        };
        let session = &unlocked.workspace;
        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        let database = &unlocked.database;
        let fingerprint = digest(&("change", &change))?;
        let transition = Transition::from(&change);
        let view = unlocked.drafts.accept(
            session,
            auth,
            revision,
            operation,
            fingerprint,
            transition,
            |payload, is_new| {
                payload.form.apply(
                    change,
                    &mut payload.totp,
                    &mut payload.passkey,
                    is_new,
                    |group| editable_group(database, group),
                    || known_tags,
                )
            },
        )?;
        unlocked.drafts.uploads.reconcile(&view);
        Ok(view)
    }

    #[allow(clippy::too_many_arguments)]
    fn accept(
        &mut self,
        session: &str,
        auth: &Authenticated,
        revision: &Revision,
        operation: u64,
        fingerprint: [u8; 32],
        transition: Transition,
        apply: impl FnOnce(&mut Payload, bool) -> Result<Option<Zeroizing<String>>, Error>,
    ) -> Result<View, Error> {
        let record = self.check(session, auth, revision)?;

        if record.binding.version != revision.version {
            let last = record
                .payload
                .accepted
                .as_ref()
                .filter(|last| {
                    last.previous_version == revision.version && last.operation == operation
                })
                .ok_or(Error::StaleRevision)?;
            if last.fingerprint != fingerprint {
                return Err(Error::ConflictingRetry);
            }
            return Ok(record.payload.view(&record.binding, session, true));
        }

        let mut payload = record.payload.clone();
        let last_added_field = match transition {
            Transition::Undo => {
                payload.step_history(true)?;
                None
            }
            Transition::Redo => {
                payload.step_history(false)?;
                None
            }
            Transition::Edit(input) => {
                let before = payload.snapshot();
                let added = apply(&mut payload, record.binding.entry.is_none())?;
                payload.record_edit(before, input, session)?;
                added
            }
        };
        payload.accepted = Some(Accepted {
            previous_version: revision.version,
            operation,
            fingerprint,
            last_added_field,
        });
        let version = record.binding.version.checked_add(1).ok_or(Error::Limit)?;
        let binding = Binding {
            version,
            dirty: payload.form.fingerprint(&payload.totp, &payload.passkey)?
                != payload.initial_form,
            ..record.binding.clone()
        };
        loop {
            match payload.encoded_len(MAX_PAYLOAD_BYTES) {
                Ok(length) if length <= MAX_PAYLOAD_BYTES => break,
                Ok(_) | Err(Error::Limit) if payload.trim_history() => continue,
                Ok(_) => return Err(Error::Limit),
                Err(error) => return Err(error),
            }
        }
        let view = payload.view(&binding, session, true);
        self.record = Some(Record { binding, payload });
        Ok(view)
    }

    fn discard(
        &mut self,
        session: &str,
        auth: &Authenticated,
        revision: &Revision,
    ) -> Result<(), Error> {
        self.current_record(session, auth, revision)?;
        self.clear();
        Ok(())
    }

    fn check(
        &self,
        session: &str,
        auth: &Authenticated,
        revision: &Revision,
    ) -> Result<&Record, Error> {
        if revision.session != session {
            return Err(Error::StaleSession);
        }
        let record = self
            .record
            .as_ref()
            .filter(|r| r.binding.draft == revision.draft)
            .ok_or(Error::NoDraft)?;
        if record.binding.identity != auth.identity
            || record.binding.base != auth.base
            || record.binding.remote_version != auth.remote_version
        {
            return Err(Error::BaseChanged);
        }
        Ok(record)
    }

    fn current_record(
        &self,
        session: &str,
        auth: &Authenticated,
        revision: &Revision,
    ) -> Result<&Record, Error> {
        let record = self.check(session, auth, revision)?;
        if record.binding.version != revision.version {
            return Err(Error::StaleRevision);
        }
        Ok(record)
    }

    pub(super) fn clear(&mut self) {
        *self = Self::default();
    }
}

pub(super) fn editable_group(db: &Database, group: Uuid) -> bool {
    let group = GroupId::from_uuid(group);
    db.group(group).is_some() && !crate::view::is_group_in_recycle_bin(db, group)
}

fn authorized<'a>(unlocked: Option<&'a Unlocked>, session: &str) -> Result<&'a Unlocked, Error> {
    unlocked
        .filter(|state| state.workspace == session)
        .ok_or(Error::StaleSession)
}

fn authorized_mut<'a>(
    unlocked: Option<&'a mut Unlocked>,
    session: &str,
) -> Result<&'a mut Unlocked, Error> {
    unlocked
        .filter(|state| state.workspace == session)
        .ok_or(Error::StaleSession)
}

impl Core {
    pub fn begin_draft(&self, session: &str, target: Target) -> Result<View, Error> {
        self.with(|s| {
            s.ensure_draft_idle(session)?;
            Store::start(authorized_mut(s.unlocked.as_mut(), session)?, target)
        })
    }

    pub fn begin_draft_for(
        &self,
        session: &str,
        entry_id: Option<&str>,
        group_id: Option<&str>,
    ) -> Result<View, Error> {
        let target = Target::resolve(entry_id, group_id)?;
        self.begin_draft(session, target)
    }

    pub fn resume_draft(&self, session: &str) -> Result<Option<View>, Error> {
        self.with(|s| {
            let unlocked = authorized(s.unlocked.as_ref(), session)?;
            unlocked.drafts.resume(unlocked)
        })
    }

    pub fn update_draft(
        &self,
        session: &str,
        revision: &Revision,
        operation: u64,
        change: Change,
    ) -> Result<View, Error> {
        self.with(|s| {
            s.ensure_draft_idle(session)?;
            Store::update(
                authorized_mut(s.unlocked.as_mut(), session)?,
                revision,
                operation,
                change,
            )
        })
    }

    pub fn discard_draft(&self, session: &str, revision: &Revision) -> Result<(), Error> {
        self.with(|s| {
            s.ensure_draft_idle(session)?;
            let cleared_totp = {
                let unlocked = authorized_mut(s.unlocked.as_mut(), session)?;
                let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
                unlocked.drafts.discard(session, auth, revision)?;
                let holds_read = unlocked
                    .totp_setup
                    .as_ref()
                    .is_some_and(totp_setup::PendingTotpSetup::has_reading_reference);
                if !holds_read {
                    unlocked
                        .totp_setup
                        .take()
                        .and_then(|setup| setup.receipt_token())
                } else {
                    None
                }
            };
            if let Some(token) = cleared_totp {
                s.tokens.remove(token);
            }
            Ok(())
        })
    }

    pub fn fill_draft_password(
        &self,
        session: &str,
        revision: &Revision,
        operation: u64,
        candidate: Token,
    ) -> Result<View, Error> {
        self.with(|state| {
            state.ensure_draft_idle(session)?;
            let unlocked = authorized_mut(state.unlocked.as_mut(), session)?;
            let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
            let current = unlocked
                .generator
                .as_ref()
                .filter(|item| item.id == candidate && item.revision.as_ref() == Some(revision));
            let value = current.map(|item| item.value.clone());
            let fingerprint = digest(&("generated password", candidate))?;
            let view = unlocked.drafts.accept(
                session,
                auth,
                revision,
                operation,
                fingerprint,
                Transition::Edit(None),
                |payload, _| {
                    let value = value.ok_or(Error::GeneratorCandidateExpired)?;
                    payload.form.set_value(fields::PASSWORD, value)?;
                    Ok(None)
                },
            )?;
            if current.is_some() {
                unlocked.generator = None;
            }
            unlocked.drafts.uploads.reconcile(&view);
            Ok(view)
        })
    }
}

impl super::State {
    fn ensure_draft_idle(&self, session: &str) -> Result<(), Error> {
        if self
            .unlocked
            .as_ref()
            .is_some_and(|vault| vault.workspace == session)
            && self
                .save
                .pending
                .as_ref()
                .is_some_and(|save| save.blocks_changes_to(self, session))
        {
            return Err(Error::Busy);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cached_payload_size_matches_the_encoded_payload_through_undo_and_redo() {
        let mut payload = Payload::new(Form::new(Template::Login, Uuid::nil())).unwrap();
        let check = |payload: &mut Payload| {
            let exact = encode_bounded(&*payload, MAX_PAYLOAD_BYTES).unwrap().len();
            assert_eq!(payload.encoded_len(MAX_PAYLOAD_BYTES).unwrap(), exact);
        };
        check(&mut payload);
        for i in 1..=5 {
            let before = payload.snapshot();
            payload
                .form
                .set_value(fields::TITLE, Zeroizing::new("é".repeat(i * 3)))
                .unwrap();
            payload.record_edit(before, None, "synthetic").unwrap();
            check(&mut payload);
        }
        for _ in 0..3 {
            payload.step_history(true).unwrap();
            check(&mut payload);
        }
        payload.step_history(false).unwrap();
        check(&mut payload);
    }

    #[test]
    fn accepting_more_than_the_history_limit_drops_only_the_oldest_steps() {
        let mut payload = Payload::new(Form::new(Template::Login, Uuid::nil())).unwrap();
        for i in 1..=MAX_HISTORY + 1 {
            let before = payload.snapshot();
            payload
                .form
                .set_value(fields::TITLE, Zeroizing::new(i.to_string()))
                .unwrap();
            payload.record_edit(before, None, "synthetic").unwrap();
        }
        for _ in 0..MAX_HISTORY {
            payload.step_history(true).unwrap();
        }
        assert_eq!(payload.step_history(true), Err(Error::HistoryUnavailable));
        assert!(payload.form.fields[0].value.as_str() == "1");
        for _ in 0..MAX_HISTORY {
            payload.step_history(false).unwrap();
        }
        assert_eq!(payload.step_history(false), Err(Error::HistoryUnavailable));
        assert!(payload.form.fields[0].value.as_str() == (MAX_HISTORY + 1).to_string());
    }

    #[test]
    fn oversized_draft_edit_preserves_current_revision() {
        let auth = Authenticated {
            identity: FileIdentity {
                scope: "fixture".into(),
                value: "draft-file".into(),
            },
            remote_version: None,
            base: [7; 32],
            key_file: None,
            kdf_key: None,
        };
        let binding = Binding {
            identity: auth.identity.clone(),
            remote_version: auth.remote_version.clone(),
            base: auth.base,
            entry: None,
            initial_group: Uuid::nil(),
            draft: Uuid::new_v4(),
            version: 0,
            dirty: false,
        };
        let revision = binding.revision("session");
        let mut store = Store {
            record: Some(Record {
                binding,
                payload: Payload::new(Form::new(Template::Login, Uuid::nil())).unwrap(),
            }),
            ..Store::default()
        };
        let result = store.accept(
            "session",
            &auth,
            &revision,
            1,
            [0; 32],
            Transition::Edit(None),
            |payload, _| {
                payload.form.fields[0].value = Zeroizing::new("x".repeat(MAX_DRAFT_BYTES));
                Ok(None)
            },
        );
        assert_eq!(result.err(), Some(Error::Limit));
        let record = store.current_record("session", &auth, &revision).unwrap();
        assert!(!record.binding.dirty);
        assert!(record.payload.form.fields[0].value.is_empty());
        assert!(record.payload.history.undo.is_empty());
    }

    #[test]
    fn memory_draft_checks_session_version_and_base() {
        let mut auth = Authenticated {
            identity: FileIdentity {
                scope: "fixture".into(),
                value: "draft-file".into(),
            },
            remote_version: None,
            base: [7; 32],
            key_file: None,
            kdf_key: None,
        };
        let binding = Binding {
            identity: auth.identity.clone(),
            remote_version: auth.remote_version.clone(),
            base: auth.base,
            entry: None,
            initial_group: Uuid::nil(),
            draft: Uuid::new_v4(),
            version: 1,
            dirty: true,
        };
        let mut revision = binding.revision("session");
        let store = Store {
            record: Some(Record {
                binding,
                payload: Payload::new(Form::new(Template::Login, Uuid::nil())).unwrap(),
            }),
            ..Store::default()
        };
        assert!(store.is_current("session", &auth, &revision));
        assert_eq!(
            store.current_record("other", &auth, &revision).err(),
            Some(Error::StaleSession)
        );
        revision.version -= 1;
        assert_eq!(
            store.current_record("session", &auth, &revision).err(),
            Some(Error::StaleRevision)
        );
        revision.version += 1;
        auth.base[0] ^= 1;
        assert_eq!(
            store.current_record("session", &auth, &revision).err(),
            Some(Error::BaseChanged)
        );
    }

    #[test]
    fn attachment_slow_save_warning_uses_10_mib_threshold() {
        let just_under = Attachment {
            name: Zeroizing::new("under.bin".into()),
            size: attachments::SLOW_SAVE_ATTACHMENT_BYTES - 1,
            state: AttachmentState::Saved,
            blob: None,
        };
        let at_threshold = Attachment {
            name: Zeroizing::new("large.bin".into()),
            size: attachments::SLOW_SAVE_ATTACHMENT_BYTES,
            state: AttachmentState::Added,
            blob: None,
        };
        assert!(!just_under.slow_save_warning());
        assert!(at_threshold.slow_save_warning());
    }
}
