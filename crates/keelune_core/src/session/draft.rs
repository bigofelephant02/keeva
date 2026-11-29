//! Process-local, authenticated editing drafts. This module has no KDBX write path.
pub(super) mod attachment_picker;
mod attachments;
mod model;
pub(super) mod write;

pub use attachment_picker::{AttachmentPickerReply, AttachmentPickerStatus};
pub use attachments::{Attachment, AttachmentState, CHUNK_BYTES, Upload};
pub use model::{Change, Field, Form, Template};

use chacha20poly1305::{
    XChaCha20Poly1305, XNonce,
    aead::{AeadInPlace, KeyInit},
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
use crate::view::bin;
use attachments::Uploads;
use model::TotpEdit;

static DRAFT_KDF_GATE: std::sync::Mutex<()> = std::sync::Mutex::new(());

const MAX_DRAFTS: usize = 8;
const MAX_DRAFT_BYTES: usize = 1024 * 1024;
const DOMAIN: &str = "Keelune authenticated process draft v1";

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

pub struct View {
    pub revision: Revision,
    pub entry: Option<Uuid>,
    pub dirty: bool,
    pub form: Form,
}

/// Generated at most once for a Core. This salt survives lock. It is not a key.
pub(super) fn new_salt() -> Option<[u8; 32]> {
    let mut salt = [0; 32];
    getrandom::fill(&mut salt).ok()?;
    Some(salt)
}

/// The file identity comes from the same descriptor as the authenticated bytes.
/// This object belongs only to the unlocked state and is dropped on lock.
pub(super) struct Authenticated {
    identity: FileIdentity,
    base: [u8; 32],
    key: Zeroizing<[u8; 32]>,
    key_file: Option<Zeroizing<String>>,
}

impl Authenticated {
    pub(super) fn derive(
        salt: &[u8; 32],
        identity: FileIdentity,
        encrypted: &[u8],
        password_digest: &[u8; 32],
        key_file: Option<&str>,
    ) -> Option<Self> {
        if identity.scope.len() > 1024
            || identity.value.len() > 1024
            || (password_digest == &super::password_digest("") && key_file.is_none())
        {
            return None;
        }
        let key_file_len = key_file.map_or(0, str::len);
        let mut factors = Zeroizing::new(Vec::with_capacity(33 + key_file_len));
        factors.extend_from_slice(password_digest);
        // The optional factor is the same canonical 32-byte KDBX factor, in hex.
        // The discriminator keeps password-only and two-factor input domains apart.
        factors.push(u8::from(key_file.is_some()));
        if let Some(key_file) = key_file {
            factors.extend_from_slice(key_file.as_bytes());
        }
        let mut separated = Sha256::new();
        separated.update(DOMAIN.as_bytes());
        separated.update(salt);
        for name in [&identity.scope, &identity.value] {
            separated.update((name.len() as u64).to_be_bytes());
            separated.update(name.as_bytes());
        }
        let salt = separated.finalize();
        let params = argon2_kdf::Params::new(64 * 1024, 3, 2, Some(32)).ok()?;
        let blocks = params.block_count();
        let kdf = argon2_kdf::Argon2::new(
            argon2_kdf::Algorithm::Argon2id,
            argon2_kdf::Version::V0x13,
            params,
        );
        // The authenticated read runs outside the session lock. Bound memory
        // across overlapping reads without delaying a lock on the main state.
        let _permit = DRAFT_KDF_GATE
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        let mut memory = Zeroizing::new(Vec::new());
        memory.try_reserve_exact(blocks).ok()?;
        memory.resize(blocks, argon2_kdf::Block::default());
        let mut key = Zeroizing::new([0; 32]);
        kdf.hash_password_into_with_memory(&factors, &salt, &mut *key, &mut *memory)
            .ok()?;
        Some(Self {
            identity,
            base: Sha256::digest(encrypted).into(),
            key,
            key_file: key_file.map(|factor| Zeroizing::new(factor.to_owned())),
        })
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

    fn cipher(&self) -> XChaCha20Poly1305 {
        XChaCha20Poly1305::new((&*self.key).into())
    }
}

#[derive(Clone, Serialize)]
struct Binding {
    identity: FileIdentity,
    base: [u8; 32],
    entry: Option<Uuid>,
    draft: Uuid,
    version: u64,
    dirty: bool,
}

impl Binding {
    fn aad(&self) -> Result<Vec<u8>, Error> {
        serde_json::to_vec(&(DOMAIN, self)).map_err(|_| Error::ProtectionFailed)
    }

    fn revision(&self, session: &str) -> Revision {
        Revision {
            session: session.to_owned(),
            draft: self.draft,
            version: self.version,
        }
    }
}

#[derive(Deserialize, Serialize)]
struct Accepted {
    previous_version: u64,
    operation: u64,
    fingerprint: [u8; 32],
}

#[derive(Deserialize, Serialize)]
struct Payload {
    initial_form: [u8; 32],
    form: Form,
    totp: TotpEdit,
    accepted: Option<Accepted>,
}

impl Payload {
    fn view(self, binding: &Binding, session: &str) -> View {
        View {
            revision: binding.revision(session),
            entry: binding.entry,
            dirty: binding.dirty,
            form: self.form,
        }
    }
}

struct Sealed {
    binding: Binding,
    nonce: [u8; 24],
    tag: [u8; 16],
    ciphertext: Vec<u8>,
}

impl Sealed {
    fn seal(auth: &Authenticated, binding: Binding, payload: &Payload) -> Result<Self, Error> {
        let mut nonce = [0; 24];
        getrandom::fill(&mut nonce).map_err(|_| Error::ProtectionFailed)?;
        let mut protected = encode(payload)?;
        let tag = auth
            .cipher()
            .encrypt_in_place_detached((&nonce).into(), &binding.aad()?, &mut protected)
            .map_err(|_| Error::ProtectionFailed)?;
        Ok(Self {
            binding,
            nonce,
            tag: tag.into(),
            ciphertext: std::mem::take(&mut *protected),
        })
    }

    fn open(&self, auth: &Authenticated) -> Result<Payload, Error> {
        if self.binding.identity != auth.identity || self.binding.base != auth.base {
            return Err(Error::BaseChanged);
        }
        let mut plaintext = Zeroizing::new(self.ciphertext.clone());
        auth.cipher()
            .decrypt_in_place_detached(
                XNonce::from_slice(&self.nonce),
                &self.binding.aad()?,
                &mut plaintext,
                (&self.tag).into(),
            )
            .map_err(|_| Error::ProtectionFailed)?;
        serde_json::from_slice(&plaintext).map_err(|_| Error::ProtectionFailed)
    }
}

fn encode(value: &impl Serialize) -> Result<Zeroizing<Vec<u8>>, Error> {
    // Bound the serialized size as well as the size of each editable field.
    struct Buffer {
        bytes: Zeroizing<Vec<u8>>,
        overflow: bool,
    }
    impl std::io::Write for Buffer {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            if bytes.len() > MAX_DRAFT_BYTES.saturating_sub(self.bytes.len()) {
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

fn digest(value: &impl Serialize) -> Result<[u8; 32], Error> {
    Ok(Sha256::digest(&*encode(value)?).into())
}

/// Owns encrypted records only. At most one active draft per authenticated file.
#[derive(Default)]
pub(super) struct Store {
    sealed: Vec<Sealed>,
    uploads: Uploads,
}

pub(super) struct CloseDraft(Binding);

impl CloseDraft {
    pub(super) fn identity(&self) -> &FileIdentity {
        &self.0.identity
    }
}

impl Store {
    pub(super) fn has_draft_for(&self, unlocked: &Unlocked) -> bool {
        unlocked
            .draft_auth
            .as_ref()
            .and_then(|auth| self.position(auth))
            .is_some()
    }

    pub(super) fn next_to_close(&self, preferred: Option<&FileIdentity>) -> Option<CloseDraft> {
        let dirty = || {
            self.sealed
                .iter()
                .map(|record| &record.binding)
                .filter(|binding| binding.dirty)
        };
        let binding = dirty()
            .find(|binding| Some(&binding.identity) == preferred)
            .or_else(|| dirty().next())?;
        Some(CloseDraft(binding.clone()))
    }

    pub(super) fn close_revision(
        &self,
        draft: &CloseDraft,
        unlocked: &Unlocked,
    ) -> Option<Revision> {
        let auth = unlocked.draft_auth.as_ref()?;
        let binding = &draft.0;
        if auth.identity != binding.identity || auth.base != binding.base {
            return None;
        }
        let revision = binding.revision(&unlocked.workspace);
        self.is_current(unlocked, &revision).then_some(revision)
    }
    pub(super) fn is_current(&self, unlocked: &Unlocked, revision: &Revision) -> bool {
        self.current_record(unlocked, revision).is_ok()
    }

    pub(super) fn save_source(
        &self,
        unlocked: &Unlocked,
        revision: &Revision,
    ) -> Result<(FileIdentity, [u8; 32], Uuid), write::CandidateError> {
        let (record, auth) = self.current_record(unlocked, revision)?;
        if self.uploads.has_pending(revision.draft) {
            return Err(Error::Busy.into());
        }
        if !record.binding.dirty {
            return Err(write::CandidateError::NoChanges);
        }
        if record.open(auth)?.form.title_required() {
            return Err(Error::TitleRequired.into());
        }
        Ok((
            auth.identity.clone(),
            auth.source_version(),
            record.binding.entry.unwrap_or(revision.draft),
        ))
    }

    pub(super) fn complete_saved(
        &mut self,
        revision: &Revision,
        identity: &FileIdentity,
        digest: [u8; 32],
    ) {
        if let Some(index) = self.sealed.iter().position(|record| {
            let binding = &record.binding;
            binding.draft == revision.draft
                && binding.version == revision.version
                && &binding.identity == identity
                && binding.base == digest
        }) {
            self.sealed.swap_remove(index);
            self.uploads.discard(revision.draft);
        }
    }

    fn position(&self, auth: &Authenticated) -> Option<usize> {
        self.sealed
            .iter()
            .position(|record| record.binding.identity == auth.identity)
    }

    fn start(&mut self, unlocked: &Unlocked, target: Target) -> Result<View, Error> {
        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        if self.position(auth).is_some() {
            return Err(Error::AlreadyOpen);
        }
        if self.sealed.len() >= MAX_DRAFTS {
            return Err(Error::Limit);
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
        let totp = TotpEdit::Unchanged;
        let payload = Payload {
            initial_form: digest(&(&form, &totp))?,
            form,
            totp,
            accepted: None,
        };
        let binding = Binding {
            identity: auth.identity.clone(),
            base: auth.base,
            entry,
            draft: Uuid::new_v4(),
            version: 0,
            dirty: false,
        };
        let record = Sealed::seal(auth, binding, &payload)?;
        let view = payload.view(&record.binding, &unlocked.workspace);
        self.sealed.push(record);
        Ok(view)
    }

    fn resume(&self, unlocked: &Unlocked) -> Result<Option<View>, Error> {
        let Some(auth) = unlocked.draft_auth.as_ref() else {
            return Ok(None);
        };
        let Some(index) = self.position(auth) else {
            return Ok(None);
        };
        let record = &self.sealed[index];
        record
            .open(auth)
            .map(|payload| Some(payload.view(&record.binding, &unlocked.workspace)))
    }

    fn update(
        &mut self,
        unlocked: &Unlocked,
        revision: &Revision,
        operation: u64,
        change: Change,
    ) -> Result<View, Error> {
        let fingerprint = digest(&("change", &change))?;
        let view = self.accept(
            unlocked,
            revision,
            operation,
            fingerprint,
            |payload, is_new| {
                payload.form.apply(
                    change,
                    &mut payload.totp,
                    is_new,
                    |group| editable_group(&unlocked.database, group),
                    || {
                        super::workspace::tags(&unlocked.database)
                            .into_iter()
                            .collect()
                    },
                )
            },
        )?;
        self.uploads.reconcile(&view);
        Ok(view)
    }

    fn accept(
        &mut self,
        unlocked: &Unlocked,
        revision: &Revision,
        operation: u64,
        fingerprint: [u8; 32],
        apply: impl FnOnce(&mut Payload, bool) -> Result<(), Error>,
    ) -> Result<View, Error> {
        let (auth, index) = self.check(unlocked, revision)?;
        let record = &self.sealed[index];
        let mut payload = record.open(auth)?;

        if record.binding.version != revision.version {
            let last = payload
                .accepted
                .as_ref()
                .filter(|last| {
                    last.previous_version == revision.version && last.operation == operation
                })
                .ok_or(Error::StaleRevision)?;
            if last.fingerprint != fingerprint {
                return Err(Error::ConflictingRetry);
            }
            return Ok(payload.view(&record.binding, &unlocked.workspace));
        }

        apply(&mut payload, record.binding.entry.is_none())?;
        payload.accepted = Some(Accepted {
            previous_version: revision.version,
            operation,
            fingerprint,
        });
        let version = record.binding.version.checked_add(1).ok_or(Error::Limit)?;
        let binding = Binding {
            version,
            dirty: digest(&(&payload.form, &payload.totp))? != payload.initial_form,
            ..record.binding.clone()
        };
        let replacement = Sealed::seal(auth, binding, &payload)?;
        let view = payload.view(&replacement.binding, &unlocked.workspace);
        self.sealed[index] = replacement;
        Ok(view)
    }

    fn discard(&mut self, unlocked: &Unlocked, revision: &Revision) -> Result<(), Error> {
        let (_, index) = self.check(unlocked, revision)?;
        if self.sealed[index].binding.version != revision.version {
            return Err(Error::StaleRevision);
        }
        self.sealed.swap_remove(index);
        self.uploads.discard(revision.draft);
        Ok(())
    }

    fn check<'a>(
        &self,
        unlocked: &'a Unlocked,
        revision: &Revision,
    ) -> Result<(&'a Authenticated, usize), Error> {
        if revision.session != unlocked.workspace {
            return Err(Error::StaleSession);
        }
        let auth = unlocked.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        let index = self.position(auth).ok_or(Error::NoDraft)?;
        let record = &self.sealed[index];
        if record.binding.draft != revision.draft {
            return Err(Error::NoDraft);
        }
        if record.binding.base != auth.base {
            return Err(Error::BaseChanged);
        }
        Ok((auth, index))
    }

    pub(super) fn has_dirty(&self) -> bool {
        self.sealed.iter().any(|record| record.binding.dirty)
    }

    pub(super) fn clear(&mut self) {
        self.sealed.clear();
        self.uploads = Uploads::default();
    }

    pub(super) fn on_lock(&mut self) {
        self.uploads.cancel_pending();
    }
}

pub(super) fn editable_group(db: &Database, group: Uuid) -> bool {
    let group = GroupId::from_uuid(group);
    if db.group(group).is_none() {
        return false;
    }
    let recycled = bin(db);
    std::iter::successors(Some(group), |id| {
        db.group(*id)
            .and_then(|node| node.parent().map(|parent| parent.id()))
    })
    .all(|id| Some(id) != recycled)
}

fn authorized<'a>(unlocked: Option<&'a Unlocked>, session: &str) -> Result<&'a Unlocked, Error> {
    unlocked
        .filter(|state| state.workspace == session)
        .ok_or(Error::StaleSession)
}

impl Core {
    pub fn begin_draft(&self, session: &str, target: Target) -> Result<View, Error> {
        self.with(|s| {
            s.ensure_draft_idle(session)?;
            s.drafts
                .start(authorized(s.unlocked.as_ref(), session)?, target)
        })
    }

    pub fn resume_draft(&self, session: &str) -> Result<Option<View>, Error> {
        self.with(|s| s.drafts.resume(authorized(s.unlocked.as_ref(), session)?))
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
            let unlocked = authorized(s.unlocked.as_ref(), session)?;
            s.drafts.update(unlocked, revision, operation, change)
        })
    }

    pub fn discard_draft(&self, session: &str, revision: &Revision) -> Result<(), Error> {
        self.with(|s| {
            s.ensure_draft_idle(session)?;
            s.drafts
                .discard(authorized(s.unlocked.as_ref(), session)?, revision)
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
            let unlocked = state
                .unlocked
                .as_mut()
                .filter(|item| item.workspace == session)
                .ok_or(Error::StaleSession)?;
            let current = unlocked
                .generator
                .as_ref()
                .filter(|item| item.id == candidate);
            let value = current.map(|item| item.value.clone());
            let fingerprint = digest(&("generated password", candidate))?;
            let view =
                state
                    .drafts
                    .accept(unlocked, revision, operation, fingerprint, |payload, _| {
                        let value = value.ok_or(Error::GeneratorCandidateExpired)?;
                        payload.form.set_value(fields::PASSWORD, value)
                    })?;
            if current.is_some() {
                unlocked.generator = None;
            }
            state.drafts.uploads.reconcile(&view);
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
                .pending_save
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
    fn authenticated_draft_rejects_tampered_metadata_and_ciphertext() {
        let identity = FileIdentity {
            scope: "fixture".into(),
            value: "draft-file".into(),
        };
        let auth = Authenticated {
            identity: identity.clone(),
            base: [7; 32],
            key: Zeroizing::new([9; 32]),
            key_file: None,
        };
        let binding = Binding {
            identity,
            base: auth.base,
            entry: None,
            draft: Uuid::nil(),
            version: 1,
            dirty: false,
        };
        let form = Form::new(Template::Login, Uuid::nil());
        let totp = TotpEdit::Unchanged;
        let payload = Payload {
            initial_form: digest(&(&form, &totp)).unwrap(),
            form,
            totp,
            accepted: None,
        };
        let mut record = Sealed::seal(&auth, binding, &payload).unwrap();
        assert!(record.open(&auth).is_ok());
        record.binding.version = 2;
        assert_eq!(record.open(&auth).err(), Some(Error::ProtectionFailed));
        record.binding.version = 1;
        record.binding.dirty = true;
        assert_eq!(record.open(&auth).err(), Some(Error::ProtectionFailed));
        record.binding.dirty = false;
        record.ciphertext[0] ^= 1;
        assert_eq!(record.open(&auth).err(), Some(Error::ProtectionFailed));
    }
}
