//! Experimental read-only codec with bounded header, KDF and payload parsing.
#![forbid(unsafe_code)]

#[cfg(any(feature = "dev-fixtures", feature = "local-write"))]
mod conversion_budget;
#[cfg(any(feature = "dev-fixtures", feature = "local-write"))]
mod editing;
#[cfg(any(feature = "dev-fixtures", feature = "local-write"))]
mod encoding;
#[cfg(feature = "local-write")]
mod session_codec;
#[cfg(feature = "local-write")]
pub use session_codec::EditableKdbxCodec;
mod authentication;
#[cfg(feature = "local-write")]
mod creation;
#[cfg(feature = "local-write")]
mod credentials;
mod keyfile;
mod parse_budget;
mod payload;
mod preflight;
mod resident;
#[cfg(feature = "local-write")]
pub use creation::NewKdbxVault;
mod attachments;
mod history;
mod metadata;
mod recycle;
mod search_groups;
#[cfg(feature = "local-write")]
mod structural_undo;
mod structure;
mod work_budget;

mod write_keys;
mod write_references;
mod write_safety;

#[cfg(feature = "dev-fixtures")]
pub mod interop_fixture;
#[cfg(feature = "dev-fixtures")]
mod synthetic_edit;
#[cfg(feature = "dev-fixtures")]
pub use synthetic_edit::SyntheticEditCodec;

use keepass::{
    Database, DatabaseKey,
    config::DatabaseVersion,
    db::{DatabaseOpenError, EntryId, Value, fields},
};
use std::{
    cell::{Cell, RefCell},
    sync::Mutex,
};
use vault_application::{UnlockCredentials, VaultCodec, VaultDocument};
use vault_domain::{CoreError, EntrySummary, MAX_PAGE_SIZE, ReadOnlyReason};

// One KDF/decode at a time per native image. No host mutex is held while waiting.
// Epoch/generation validation still happens in CoreHost before publication.
static DECODE_GATE: Mutex<()> = Mutex::new(());

pub const MAX_DATABASE_BYTES: usize = 32 * 1024 * 1024;
pub const MAX_PASSWORD_BYTES: usize = vault_domain::input_policy::MAX_PASSWORD_BYTES;
pub const MAX_KEYFILE_BYTES: usize = keyfile::MAX_KEYFILE_BYTES;
const MAX_SUMMARY_FIELD_BYTES: usize = 4096;
const MAX_SELECTED_ICON_BYTES: usize = 128 * 1024;

pub struct KdbxCodec;

struct KdbxDocument {
    database: Database,
    authentication: authentication::Authentication,
    #[cfg(feature = "local-write")]
    session_key: Option<session_codec::SessionKey>,
    // Stable pagination order without duplicating the decrypted database in a DTO cache.
    order: Vec<EntryId>,
    restrictions: Vec<ReadOnlyReason>,
    #[cfg(feature = "dev-fixtures")]
    fixture_mode: Option<synthetic_edit::FixtureMode>,
    // Last field: destroy the database (including protected fields) and indexes
    // before returning its charge to other models.
    _resident: resident::Lease,
}

impl VaultCodec for KdbxCodec {
    fn unlock_with_password_digest(
        &self,
        encrypted: &[u8],
        digest: &[u8],
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        authentication::decode_quick(encrypted, digest)
            .map(|d| Box::new(d) as Box<dyn VaultDocument>)
    }

    fn unlock(
        &self,
        encrypted: &[u8],
        password: &str,
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        self.unlock_with_credentials(
            encrypted,
            UnlockCredentials {
                password: Some(password),
                keyfile: None,
            },
        )
    }

    fn unlock_with_credentials(
        &self,
        encrypted: &[u8],
        credentials: UnlockCredentials<'_>,
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        let authentication = authentication::Authentication::primary(&credentials)?;
        let mut document = decode_document(encrypted, credentials)?;
        document.authentication = authentication;
        Ok(Box::new(document))
    }
}

fn decode_document(
    encrypted: &[u8],
    credentials: UnlockCredentials<'_>,
) -> Result<KdbxDocument, CoreError> {
    decode_document_with_budget(encrypted, credentials, resident::shared())
}
fn decode_document_with_budget(
    encrypted: &[u8],
    credentials: UnlockCredentials<'_>,
    budget: std::sync::Arc<resident::Budget>,
) -> Result<KdbxDocument, CoreError> {
    decode_document_with_budgets(
        encrypted,
        credentials,
        budget,
        parse_budget::shared(),
        || {},
    )
}
fn decode_document_with_budgets(
    encrypted: &[u8],
    credentials: UnlockCredentials<'_>,
    budget: std::sync::Arc<resident::Budget>,
    parsing: std::sync::Arc<resident::Budget>,
    admitted: impl Fn(),
) -> Result<KdbxDocument, CoreError> {
    decode_document_with_work_budgets(
        encrypted,
        credentials,
        budget,
        parsing,
        work_budget::shared(),
        admitted,
        || {},
    )
}
fn decode_document_with_work_budgets(
    encrypted: &[u8],
    credentials: UnlockCredentials<'_>,
    budget: std::sync::Arc<resident::Budget>,
    parsing: std::sync::Arc<resident::Budget>,
    working: std::sync::Arc<resident::Budget>,
    admitted: impl Fn(),
    work_admitted: impl FnOnce(),
) -> Result<KdbxDocument, CoreError> {
    if encrypted.len() > MAX_DATABASE_BYTES
        || credentials
            .password
            .is_some_and(|password| password.len() > MAX_PASSWORD_BYTES)
        || credentials
            .keyfile
            .is_some_and(|keyfile| keyfile.len() > MAX_KEYFILE_BYTES)
    {
        return Err(CoreError::ResourceLimit);
    }
    if credentials.password.is_none() && credentials.keyfile.is_none() {
        return Err(CoreError::InvalidArgument);
    }
    decode_document_with_key(
        encrypted,
        || credentials_key(&credentials),
        budget,
        parsing,
        working,
        admitted,
        work_admitted,
    )
}
fn credentials_key(credentials: &UnlockCredentials<'_>) -> Result<DatabaseKey, CoreError> {
    let mut key = DatabaseKey::new();
    if let Some(password) = credentials.password {
        key = key.with_password(password);
    }
    if let Some(input) = credentials.keyfile {
        let canonical = keyfile::canonical(input)?;
        key = key
            .with_keyfile(&mut canonical.as_bytes())
            .map_err(|_| CoreError::InvalidKeyFile)?;
    }
    Ok(key)
}
fn decode_document_with_key(
    encrypted: &[u8],
    key_factory: impl FnOnce() -> Result<DatabaseKey, CoreError>,
    budget: std::sync::Arc<resident::Budget>,
    parsing: std::sync::Arc<resident::Budget>,
    working: std::sync::Arc<resident::Budget>,
    admitted: impl Fn(),
    work_admitted: impl FnOnce(),
) -> Result<KdbxDocument, CoreError> {
    if encrypted.len() > MAX_DATABASE_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    check_supported_version(encrypted)?;
    let work = preflight::inspect_work(encrypted)?;
    let _decode_permit = DECODE_GATE.lock().map_err(|_| CoreError::Internal)?;
    let front_lease = RefCell::new(Some(
        working.reserve(work_budget::read_charge(work, encrypted.len())?)?,
    ));
    work_admitted();
    let key = key_factory()?;
    let assessment = Cell::new(None);
    let parse_lease = RefCell::new(None);
    let validate = |data: &[u8]| {
        let charge = payload::validation_charge(data).map_err(map_payload_error)?;
        let mut lease = parse_lease
            .try_borrow_mut()
            .map_err(|_| DatabaseOpenError::ResourceLimit)?;
        if lease.is_some() {
            return Err(DatabaseOpenError::ResourceLimit);
        }
        *lease = Some(
            parsing
                .reserve(charge)
                .map_err(|_| DatabaseOpenError::ResourceLimit)?,
        );
        drop(lease);
        // KDF/verified ciphertext/compressed owners have finished. Pay for the
        // actual authenticated payload/model phase before returning front quota.
        front_lease.borrow_mut().take();
        admitted();
        write_references::read_identity(data)
            .map_err(|_| map_payload_error(CoreError::InvalidDatabase))?;
        assessment.set(write_safety::assess_payload(data));
        Ok(())
    };
    let limits = keepass::db::Kdbx4ReadLimits {
        payload_bytes: payload::MAX_PAYLOAD_BYTES,
        binary_bytes: payload::MAX_BINARY_BYTES,
        validate_payload: &validate,
    };
    let database = Database::parse_kdbx4_limited(encrypted, key, &limits).map_err(map_error)?;
    let mut order: Vec<_> = database
        .iter_all_entries()
        .map(|entry| entry.id())
        .collect();
    order.sort_unstable_by_key(|id| id.uuid());
    let mut restrictions = vec![ReadOnlyReason::FormatNotFullyValidated];
    if write_safety::header(encrypted).is_err() {
        restrictions.push(ReadOnlyReason::UnmodeledData);
    }
    if let Some(reason) = assessment.get()
        && !restrictions.contains(&reason)
    {
        restrictions.push(reason);
    }
    let charge = model_charge(&database, order.capacity(), restrictions.capacity())?;
    let lease = budget.reserve(charge)?;
    // Vendor DTO/inner-header/XML owners have actually returned. The resulting
    // model and indexes are now paid by their own retained-model reservation.
    drop(parse_lease);
    Ok(KdbxDocument {
        database,
        authentication: authentication::Authentication::default(),
        #[cfg(feature = "local-write")]
        session_key: None,
        order,
        restrictions,
        #[cfg(feature = "dev-fixtures")]
        fixture_mode: None,
        _resident: lease,
    })
}

fn model_charge(
    database: &Database,
    order_capacity: usize,
    reason_capacity: usize,
) -> Result<usize, CoreError> {
    std::mem::size_of::<KdbxDocument>()
        .checked_add(
            database
                .heap_allocation_charge()
                .ok_or(CoreError::ResourceLimit)?,
        )
        .and_then(|value| {
            value.checked_add(order_capacity.checked_mul(std::mem::size_of::<EntryId>())?)
        })
        .and_then(|value| {
            value.checked_add(reason_capacity.checked_mul(std::mem::size_of::<ReadOnlyReason>())?)
        })
        .ok_or(CoreError::ResourceLimit)
}
#[cfg(any(feature = "dev-fixtures", feature = "local-write"))]
fn document_charge(document: &KdbxDocument) -> Result<usize, CoreError> {
    model_charge(
        &document.database,
        document.order.capacity(),
        document.restrictions.capacity(),
    )
}

fn map_payload_error(error: CoreError) -> DatabaseOpenError {
    match error {
        CoreError::ResourceLimit => DatabaseOpenError::ResourceLimit,
        CoreError::UnsupportedFormat => DatabaseOpenError::UnsupportedVersion,
        _ => DatabaseOpenError::Io(std::io::ErrorKind::InvalidData.into()),
    }
}

/// Check only the outer version header, without authenticating or decoding.
pub fn check_supported_version(encrypted: &[u8]) -> Result<(), CoreError> {
    supported_version_minor(encrypted).map(|_| ())
}

pub fn supported_version_minor(encrypted: &[u8]) -> Result<u16, CoreError> {
    if encrypted.len() < 12 {
        return Err(CoreError::InvalidDatabase);
    }
    let version = Database::get_version(&mut &encrypted[..]).map_err(map_error)?;
    match version {
        DatabaseVersion::KDB4(minor @ (0 | 1)) => Ok(minor),
        _ => Err(CoreError::UnsupportedFormat),
    }
}

fn map_error(error: DatabaseOpenError) -> CoreError {
    match error {
        DatabaseOpenError::ResourceLimit => CoreError::ResourceLimit,
        // Header authentication cannot distinguish a wrong password from tampering.
        DatabaseOpenError::Key(_) => CoreError::AuthenticationFailed,
        DatabaseOpenError::UnsupportedVersion => CoreError::UnsupportedFormat,
        _ => CoreError::InvalidDatabase,
    }
}

fn summary_field(value: Option<&Value<String>>) -> Option<String> {
    match value {
        // Do not silently reveal protected title/user-name values in list views.
        Some(Value::Unprotected(text)) => {
            let mut end = text.len().min(MAX_SUMMARY_FIELD_BYTES);
            while !text.is_char_boundary(end) {
                end -= 1;
            }
            Some(text[..end].to_owned())
        }
        _ => None,
    }
}

impl KdbxDocument {
    fn entry_for_edit(&self, id: &str) -> Result<keepass::db::EntryRef<'_>, CoreError> {
        let entry = self.selected_entry(id)?;
        recycle::require_not_recycled(&self.database, entry.parent().id())?;
        Ok(entry)
    }

    fn selected_entry(&self, id: &str) -> Result<keepass::db::EntryRef<'_>, CoreError> {
        let uuid = id.parse().map_err(|_| CoreError::InvalidArgument)?;
        let position = self
            .order
            .binary_search_by_key(&uuid, |id| id.uuid())
            .map_err(|_| CoreError::NotFound)?;
        self.database
            .entry(self.order[position])
            .ok_or(CoreError::NotFound)
    }
}
impl VaultDocument for KdbxDocument {
    fn has_quick_unlock_material(&self) -> bool {
        self.authentication.material.is_some()
    }
    fn authentication_origin(&self) -> vault_application::AuthenticationOrigin {
        self.authentication.origin
    }
    fn take_quick_unlock_material(
        &mut self,
    ) -> Option<Box<dyn vault_application::QuickUnlockMaterial>> {
        self.authentication
            .material
            .take()
            .map(|v| Box::new(v) as Box<dyn vault_application::QuickUnlockMaterial>)
    }

    fn vault_settings(&self) -> Result<vault_domain::VaultSettings, CoreError> {
        metadata::settings(self)
    }
    fn vault_name(&self) -> Option<&str> {
        self.database.meta.database_name.as_deref()
    }
    fn attachments(
        &self,
        id: &str,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<vault_domain::AttachmentSummary>), CoreError> {
        attachments::page(self, id, offset, limit)
    }
    fn attachment_bytes(&self, id: &str, name: &str) -> Result<&[u8], CoreError> {
        let entry = self.selected_entry(id)?;
        let data = entry
            .attachment_data_by_name(name)
            .ok_or(CoreError::NotFound)?;
        Ok(data.get().as_slice())
    }

    #[cfg(feature = "local-write")]
    fn supports_recovery_save(&self) -> bool {
        self.session_key.is_some() && self.restrictions == [ReadOnlyReason::FormatNotFullyValidated]
    }

    #[cfg(feature = "local-write")]
    fn stage_credentials(
        &self,
        credentials: UnlockCredentials<'_>,
    ) -> Result<vault_application::StagedEdit, CoreError> {
        credentials::stage(self, credentials)
    }
    #[cfg(feature = "local-write")]
    fn stage_edit(
        &self,
        id: &str,
        fields: &[vault_domain::FieldEdit],
    ) -> Result<vault_application::StagedEdit, CoreError> {
        editing::stage_fields(self, id, fields, None, None, &[])
    }
    #[cfg(feature = "local-write")]
    fn stage_edit_in_group(
        &self,
        id: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
    ) -> Result<vault_application::StagedEdit, CoreError> {
        editing::stage_fields(self, id, fields, group, None, &[])
    }
    #[cfg(feature = "local-write")]
    fn stage_edit_with_tags(
        &self,
        id: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        tags: Option<&[String]>,
    ) -> Result<vault_application::StagedEdit, CoreError> {
        editing::stage_fields(self, id, fields, group, tags, &[])
    }

    #[cfg(feature = "local-write")]
    fn stage_edit_with_tags_and_removals(
        &self,
        id: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        tags: Option<&[String]>,
        removals: &[&str],
    ) -> Result<vault_application::StagedEdit, CoreError> {
        editing::stage_fields(self, id, fields, group, tags, removals)
    }

    #[cfg(feature = "local-write")]
    fn stage_entry_edit(
        &self,
        edit: vault_domain::EntryEdit<'_>,
    ) -> Result<vault_application::StagedEdit, CoreError> {
        editing::stage_entry(self, edit)
    }

    fn recycle_group_location(
        &self,
        id: Option<&str>,
    ) -> Result<Option<vault_application::recycle_restore::RecycleGroupLocation>, CoreError> {
        let id = match id {
            Some(id) => {
                keepass::db::GroupId::from_uuid(id.parse().map_err(|_| CoreError::InvalidArgument)?)
            }
            None => self.database.root().id(),
        };
        let Some(group) = self.database.group(id) else {
            return Ok(None);
        };
        let bin = recycle::bin(&self.database);
        let recycled = bin.is_some_and(|bin| recycle::under(&self.database, id, bin));
        let origin = bin
            .filter(|bin| recycled && *bin != id)
            .map(|bin| {
                recycle::origin(
                    &self.database,
                    recycle::group_original_parent(&group, bin),
                    bin,
                )
            })
            .transpose()?;
        Ok(Some(
            vault_application::recycle_restore::RecycleGroupLocation {
                id: id.uuid().to_string(),
                path: if recycled {
                    String::new()
                } else {
                    recycle::group_path(&self.database, id, None)?
                },
                recycled,
                origin,
            },
        ))
    }

    fn validate_move_target(&self, target: &vault_domain::MoveTarget<'_>) -> Result<(), CoreError> {
        let destination = structure::group(self, Some(target.destination))?;
        if target.group {
            let id = structure::group(self, Some(target.id))?;
            structure::validate_group_move(&self.database, id, destination)
        } else {
            let id = self.selected_entry(target.id)?.id();
            structure::validate_entry_move(&self.database, id, destination)
        }
    }

    fn validate_tag_edit(&self, edit: vault_domain::EntryTagEdit<'_>) -> Result<(), CoreError> {
        structure::validate_tag_edit(self, edit)
    }

    fn validate_entry_workspace_target(
        &self,
        target: vault_domain::EntryWorkspaceTarget<'_>,
    ) -> Result<vault_domain::EntryWorkspaceTargetCheck, CoreError> {
        use vault_domain::EntryWorkspaceTargetCheck as Check;
        let vault_domain::EntryWorkspaceTarget {
            id,
            group,
            fields,
            attachment_removals,
            attachment_additions,
        } = target;
        if let Some(id) = id {
            let entry = self.entry_for_edit(id)?;
            structure::validate_field_edit_targets(&entry, fields.iter().copied())?;
            for name in attachment_removals {
                attachments::validate_removal(&entry, name)?;
            }
            if attachment_additions.iter().any(|name| {
                attachments::addition_conflicts(&entry, name, attachment_removals)
            }) {
                return Ok(Check::AttachmentNameConflict);
            }
        } else if !attachment_removals.is_empty() {
            return Err(CoreError::InvalidArgument);
        }
        if id.is_none() || group.is_some() {
            structure::editable_group(self, group)?;
        }
        Ok(Check::Valid)
    }

    fn validate_attachment_removal(&self, id: &str, name: &str) -> Result<(), CoreError> {
        attachments::validate_removal(&self.entry_for_edit(id)?, name)
    }

    fn validate_group_name_edit(&self, target: Option<&str>, name: &str) -> Result<(), CoreError> {
        structure::group_name_target(self, target, name).map(|_| ())
    }

    fn validate_recycle_removal(
        &self,
        target: vault_domain::RecycleRemoval<'_>,
    ) -> Result<(), CoreError> {
        recycle::validate_removal(&self.database, target)
    }

    fn validate_recycle_restore(&self, target: vault_domain::RecycleRestore<'_>) -> Result<(), CoreError> {
        recycle::restore_destination(&self.database, target).map(|_| ())
    }

    fn clearable_recycle_entry_count(&self) -> Result<u64, CoreError> {
        recycle::clearable_entry_count(&self.database)
    }

    fn groups(
        &self,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<vault_domain::GroupSummary>), CoreError> {
        structure::groups(self, offset, limit)
    }
    fn page_in_group(
        &self,
        group: &str,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        structure::page(self, group, offset, limit)
    }
    #[cfg(feature = "local-write")]
    fn stage_create_entry(
        &self,
        mutation: vault_domain::VaultMutation<'_>,
    ) -> Result<(vault_application::StagedEdit, String), CoreError> {
        structure::stage_create_entry(self, mutation)
    }

    #[cfg(feature = "local-write")]
    fn stage_mutation(
        &self,
        mutation: vault_domain::VaultMutation<'_>,
    ) -> Result<vault_application::StagedEdit, CoreError> {
        structure::stage(self, mutation)
    }
    #[cfg(feature = "local-write")]
    fn stage_mutation_recorded(
        &self,
        mutation: vault_domain::VaultMutation<'_>,
    ) -> Result<vault_application::StagedStructuralEdit, CoreError> {
        structural_undo::stage_recorded(self, mutation)
    }
    #[cfg(feature = "local-write")]
    fn stage_structural_inverse(
        &self,
        receipt: &vault_domain::structural_undo::StructuralReceipt,
    ) -> Result<vault_application::StagedStructuralEdit, CoreError> {
        structural_undo::stage_inverse(self, receipt)
    }
    #[cfg(feature = "local-write")]
    fn structural_inverse_requires_snapshot(
        &self,
        receipt: &vault_domain::structural_undo::StructuralReceipt,
    ) -> Result<bool, CoreError> {
        structural_undo::requires_snapshot(self, receipt)
    }
    fn entry_location(&self, id: &str) -> Result<Option<vault_domain::EntryLocation>, CoreError> {
        let entry = self.selected_entry(id)?;
        let group = entry.parent().id();
        let bin =
            recycle::bin(&self.database).filter(|bin| recycle::under(&self.database, group, *bin));
        Ok(Some(vault_domain::EntryLocation {
            group: group.uuid().to_string(),
            name: self
                .database
                .group(group)
                .ok_or(CoreError::Internal)?
                .name
                .clone(),
            recycled: bin.is_some(),
            recycle_origin: bin
                .map(|bin| {
                    recycle::origin(
                        &self.database,
                        recycle::entry_original_parent(&entry, bin),
                        bin,
                    )
                })
                .transpose()?,
        }))
    }
    fn entry_icon(&self, id: &str) -> Result<Option<vault_domain::EntryIcon>, CoreError> {
        use base64::Engine;
        use keepass::db::Icon;
        let entry = self.selected_entry(id)?;
        Ok(match entry.icon() {
            Some(Icon::BuiltIn(index)) => Some(vault_domain::EntryIcon::BuiltIn {
                index: (*index).try_into().map_err(|_| CoreError::ResourceLimit)?,
            }),
            Some(Icon::Custom(_)) => entry.custom_icon().and_then(|icon| {
                let bytes = &icon.data;
                (bytes.len() <= MAX_SELECTED_ICON_BYTES && bytes.starts_with(b"\x89PNG\r\n\x1a\n"))
                    .then(|| vault_domain::EntryIcon::CustomPng {
                        base64: base64::engine::general_purpose::STANDARD.encode(bytes),
                    })
            }),
            None => None,
        })
    }
    fn history_page(
        &self,
        id: &str,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<vault_domain::HistorySummary>), CoreError> {
        history::page(self, id, offset, limit)
    }
    fn history_fields(
        &self,
        id: &str,
        index: u64,
    ) -> Result<Vec<vault_domain::EntryField>, CoreError> {
        history::fields(history::selected(self, id, index)?)
    }
    fn history_value(&self, id: &str, index: u64, field: &str) -> Result<String, CoreError> {
        let entry = history::selected(self, id, index)?;
        let value = entry.fields.get(field).ok_or(CoreError::NotFound)?.get();
        if value.len() > vault_domain::MAX_INTERACTIVE_FIELD_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        Ok(value.clone())
    }
    fn entry_fields(&self, id: &str) -> Result<Vec<vault_domain::EntryField>, CoreError> {
        history::fields(self.selected_entry(id)?)
    }
    fn entries_by_tag(
        &self,
        tag: &str,
        group: Option<&str>,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
        structure::entries_by_tag(self, tag, group, offset, limit)
    }
    fn tag_catalog(&self) -> Result<Vec<String>, CoreError> {
        structure::tag_catalog(self)
    }
    fn entry_tags(&self, id: &str) -> Result<Vec<String>, CoreError> {
        let entry = self.selected_entry(id)?;
        if entry.tags.iter().any(|tag| tag.is_empty() || tag.len() > vault_domain::input_policy::MAX_TAG_BYTES) {
            return Err(CoreError::ResourceLimit);
        }
        vault_domain::input_policy::tag_payload(entry.tags.iter().map(String::as_str))?;
        Ok(entry.tags.clone())
    }
    fn field_value(&self, id: &str, field: &str) -> Result<String, CoreError> {
        let entry = self.selected_entry(id)?;
        let value = entry.fields.get(field).ok_or(CoreError::NotFound)?.get();
        if value.len() > vault_domain::MAX_INTERACTIVE_FIELD_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        Ok(value.clone())
    }
    fn field_matches(&self, id: &str, name: &str, proposed: &str) -> Result<bool, CoreError> {
        let entry = self.selected_entry(id)?;
        let stored = entry.fields.get(name).ok_or(CoreError::NotFound)?.get();
        Ok(stored.as_str() == proposed)
    }
    fn search(
        &self,
        query: &str,
        group: Option<&str>,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
        let group = group.map(|id| structure::group(self, Some(id))).transpose()?;
        let query = query.to_lowercase();
        let (selected_matches, matching_groups) = match (query.is_empty(), group) {
            (true, _) => (false, None),
            (false, Some(group)) => (search_groups::selected_path_matches(&self.database, group, &query)?, None),
            (false, None) => (false, Some(search_groups::matching(&self.database, &query)?)),
        };
        let mut total = 0u64;
        let mut result = Vec::new();
        for id in &self.order {
            let entry = self.database.entry(*id).ok_or(CoreError::Internal)?;
            let parent = entry.parent().id();
            let in_scope = match group {
                Some(group) => parent == group,
                None => !recycle::is_recycled(&self.database, parent),
            };
            if !in_scope {
                continue;
            }
            let matches = query.is_empty()
                || selected_matches
                || matching_groups.as_ref().is_some_and(|groups| groups.contains(parent))
                || [fields::TITLE, fields::USERNAME, fields::URL].iter().any(|key| {
                matches!(entry.fields.get(*key), Some(Value::Unprotected(value)) if value.to_lowercase().contains(&query))
            });
            if matches {
                if total >= offset && result.len() < limit as usize {
                    result.push(vault_domain::EntrySummary {
                        id: id.uuid().to_string(),
                        title: summary_field(entry.fields.get(fields::TITLE)),
                        username: summary_field(entry.fields.get(fields::USERNAME)),
                        icon_index: match entry.icon() {
                            Some(keepass::db::Icon::BuiltIn(index)) => u32::try_from(*index).ok(),
                            _ => None,
                        },
                        entry_type: summary_field(entry.fields.get("Keeplune.Type")),
                        created_at: entry.times.creation.map(|time| time.and_utc().timestamp()),
                        modified_at: entry
                            .times
                            .last_modification
                            .map(|time| time.and_utc().timestamp()),
                        recycle_origin: None,
                    });
                }
                total += 1;
            }
        }
        Ok((total, result))
    }

    fn format_restrictions(&self) -> Vec<ReadOnlyReason> {
        #[cfg(feature = "local-write")]
        if self.supports_recovery_save() {
            return Vec::new();
        }
        self.restrictions.clone()
    }
    #[cfg(feature = "dev-fixtures")]
    fn edit_title(&mut self, id: &str, title: &str) -> Result<(), CoreError> {
        #[cfg(feature = "local-write")]
        if self.session_key.is_some() {
            return editing::edit_title(self, id, title);
        }
        synthetic_edit::edit_title(self, id, title)
    }
    #[cfg(all(feature = "local-write", not(feature = "dev-fixtures")))]
    fn edit_title(&mut self, id: &str, title: &str) -> Result<(), CoreError> {
        if self.session_key.is_none() {
            return Err(CoreError::UnsupportedFormat);
        }
        editing::edit_title(self, id, title)
    }
    #[cfg(feature = "local-write")]
    fn encode_session(&self) -> Result<Vec<u8>, CoreError> {
        session_codec::encode(self)
    }
    #[cfg(feature = "dev-fixtures")]
    fn encode(&self, credentials: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
        synthetic_edit::encode(self, credentials)
    }
    fn page(&self, offset: u64, limit: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        if limit == 0 || limit > MAX_PAGE_SIZE {
            return Err(CoreError::InvalidArgument);
        }
        let start = usize::try_from(offset)
            .unwrap_or(usize::MAX)
            .min(self.order.len());
        let end = start.saturating_add(limit as usize).min(self.order.len());
        let entries = self.order[start..end]
            .iter()
            .map(|id| {
                let entry = self.database.entry(*id).ok_or(CoreError::Internal)?;
                Ok(EntrySummary {
                    id: id.uuid().to_string(),
                    title: summary_field(entry.fields.get(fields::TITLE)),
                    username: summary_field(entry.fields.get(fields::USERNAME)),
                    icon_index: match entry.icon() {
                        Some(keepass::db::Icon::BuiltIn(index)) => u32::try_from(*index).ok(),
                        _ => None,
                    },
                    entry_type: summary_field(entry.fields.get("Keeplune.Type")),
                    created_at: entry.times.creation.map(|time| time.and_utc().timestamp()),
                    modified_at: entry
                        .times
                        .last_modification
                        .map(|time| time.and_utc().timestamp()),
                    recycle_origin: None,
                })
            })
            .collect::<Result<_, CoreError>>()?;
        Ok((self.order.len() as u64, entries))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use sha2::Digest;
    use vault_application::CoreHost;

    fn fixture_with_kdf(kdf: keepass::config::KdfConfig) -> Vec<u8> {
        let mut database = Database::new();
        database.config.kdf_config = kdf;
        {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "Synthetic mail");
            entry.set_protected(fields::USERNAME, "PRIVATE_USERNAME_SENTINEL");
            entry.set_protected(fields::PASSWORD, "PRIVATE_PASSWORD_SENTINEL");
            entry.set_unprotected(fields::NOTES, "PRIVATE_NOTE_SENTINEL");
        }
        let mut encrypted = vec![];
        database
            .save(
                &mut encrypted,
                DatabaseKey::new().with_password("fixture-only"),
            )
            .unwrap();
        encrypted
    }

    fn fixture() -> Vec<u8> {
        fixture_with_kdf(keepass::config::KdfConfig::Aes { rounds: 10 })
    }

    #[test]
    fn legacy_group_tags_do_not_match_entry_filters() {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.root_mut().tags = vec!["root-tag".into(), "shared".into()];
        let entry_id = {
            let mut root = db.root_mut();
            let mut group = root.add_group();
            group.name = "Child".into();
            group.tags = vec!["group-tag".into(), "shared".into()];
            let mut entry = group.add_entry();
            entry.tags = vec!["direct".into(), "shared".into()];
            entry.id().uuid().to_string()
        };
        let mut encrypted = Vec::new();
        db.save(
            &mut encrypted,
            DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let document = decode_document(
            &encrypted,
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        )
        .unwrap();
        assert_eq!(document.entry_tags(&entry_id).unwrap(), ["direct", "shared"]);
        assert_eq!(document.tag_catalog().unwrap(), ["direct", "shared"]);
        for tag in ["direct", "shared"] {
            assert_eq!(document.entries_by_tag(tag, None, 0, 10).unwrap().0, 1);
        }
        for tag in ["group-tag", "root-tag"] {
            assert_eq!(document.entries_by_tag(tag, None, 0, 10).unwrap().0, 0);
        }
    }

    #[cfg(feature = "local-write")]
    #[test]
    fn renaming_group_preserves_legacy_tags_in_a_saved_kdbx() {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.root_mut().tags = vec!["root-tag".into()];
        let group_id = {
            let mut root = db.root_mut();
            let mut group = root.add_group();
            group.name = "Child".into();
            group.tags = vec!["group-tag".into()];
            group.id()
        };
        let mut encrypted = Vec::new();
        db.save(
            &mut encrypted,
            DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let credentials = UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        };
        let key = session_codec::SessionKey::new(&credentials).unwrap();
        let mut document = decode_document(&encrypted, credentials).unwrap();
        document.session_key = Some(key);
        let renamed = document
            .stage_mutation(vault_domain::VaultMutation::RenameGroup {
                id: &group_id.uuid().to_string(),
                name: "Renamed child",
            })
            .unwrap();
        let reopened = decode_document(
            &renamed.encrypted,
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        )
        .unwrap();
        assert_eq!(reopened.database.root().tags, ["root-tag"]);
        let group = reopened.database.group(group_id).unwrap();
        assert_eq!(group.name, "Renamed child");
        assert_eq!(group.tags, ["group-tag"]);
    }

    #[test]
    fn selected_entry_icon_is_bounded_and_session_scoped() {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let png = base64::Engine::decode(
            &base64::engine::general_purpose::STANDARD,
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=",
        )
        .unwrap();
        let (custom_id, larger_id, built_in_id, oversized_id) = {
            let mut root = db.root_mut();
            let mut custom = root.add_entry();
            custom.set_icon_custom_new(png.clone());
            let custom_id = custom.id().uuid().to_string();
            let mut larger = root.add_entry();
            let mut larger_png = png.clone();
            larger_png.resize(48 * 1024, 0);
            larger.set_icon_custom_new(larger_png);
            let larger_id = larger.id().uuid().to_string();
            let mut built_in = root.add_entry();
            built_in.set_icon_builtin(10);
            let built_in_id = built_in.id().uuid().to_string();
            let mut oversized = root.add_entry();
            let mut oversized_png = png.clone();
            oversized_png.resize(MAX_SELECTED_ICON_BYTES + 1, 0);
            oversized.set_icon_custom_new(oversized_png);
            (
                custom_id,
                larger_id,
                built_in_id,
                oversized.id().uuid().to_string(),
            )
        };
        let mut encrypted = Vec::new();
        db.save(
            &mut encrypted,
            DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let host = vault_application::CoreHost::default();
        let token = host.unlock(&KdbxCodec, &encrypted, "fixture-only").unwrap();
        let custom = serde_json::to_value(host.entry_detail(token, &custom_id).unwrap()).unwrap();
        assert_eq!(custom["icon"]["kind"], "custom_png");
        assert_eq!(
            custom["icon"]["base64"],
            base64::Engine::encode(&base64::engine::general_purpose::STANDARD, png)
        );
        let larger = serde_json::to_value(host.entry_detail(token, &larger_id).unwrap()).unwrap();
        assert_eq!(larger["icon"]["kind"], "custom_png");
        assert!(larger["icon"]["base64"].as_str().unwrap().len() > 32 * 1024);
        let built_in =
            serde_json::to_value(host.entry_detail(token, &built_in_id).unwrap()).unwrap();
        assert_eq!(built_in["icon"]["index"], 10);
        let oversized =
            serde_json::to_value(host.entry_detail(token, &oversized_id).unwrap()).unwrap();
        assert!(oversized["icon"].is_null());
        host.lock(token.handle).unwrap();
        assert!(host.entry_detail(token, &custom_id).is_err());
    }

    #[test]
    fn selected_fields_are_explicit_and_global_search_is_not_page_local() {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        for i in 0..205 {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, format!("Synthetic {i}"));
            entry.set_unprotected(fields::URL, "https://synthetic.invalid/find-me");
            entry.set_protected(fields::PASSWORD, "PRIVATE_QUERY_SENTINEL");
            entry.set_protected(fields::USERNAME, "PRIVATE_USERNAME_SENTINEL");
            entry.set_unprotected("Synthetic empty", "");
        }
        let mut encrypted = Vec::new();
        db.save(
            &mut encrypted,
            DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let host = vault_application::CoreHost::default();
        let token = host.unlock(&KdbxCodec, &encrypted, "fixture-only").unwrap();
        let page = host.search(token, "FIND-ME", 200, 100).unwrap();
        assert_eq!((page.total, page.entries.len()), (205, 5));
        assert_eq!(
            host.search(token, "PRIVATE_QUERY_SENTINEL", 0, 100)
                .unwrap()
                .total,
            0
        );
        assert_eq!(
            host.search(token, "PRIVATE_USERNAME_SENTINEL", 0, 100)
                .unwrap()
                .total,
            0
        );
        let id = &page.entries[0].id;
        let detail = host.entry_detail(token, id).unwrap();
        let group_id = detail.location.as_ref().unwrap().group.as_str();
        let group_page = host.groups(token, 0, 100).unwrap();
        assert!(group_page.groups.iter().any(|group| group.id == group_id));
        assert_eq!(
            detail.location.as_ref().unwrap().name,
            group_page
                .groups
                .iter()
                .find(|group| group.id == group_id)
                .unwrap()
                .name
        );
        let metadata = serde_json::to_string(&detail).unwrap();
        assert!(!metadata.contains("PRIVATE_QUERY_SENTINEL"));
        assert!(
            detail
                .fields
                .iter()
                .any(|f| f.name == fields::PASSWORD && f.protected)
        );
        assert!(
            detail
                .fields
                .iter()
                .any(|f| f.name == "Synthetic empty" && f.empty)
        );
        assert!(
            detail
                .fields
                .iter()
                .any(|f| f.name == fields::PASSWORD && !f.empty)
        );
        assert!(
            host.field_value(token, id, fields::PASSWORD).unwrap().value
                == "PRIVATE_QUERY_SENTINEL"
        );
        assert!(matches!(
            host.field_value(token, id, "missing"),
            Err(CoreError::NotFound)
        ));
        host.lock(token.handle).unwrap();
        assert!(matches!(
            host.field_value(token, id, fields::PASSWORD),
            Err(CoreError::StaleEpoch)
        ));
        assert!(matches!(
            host.entry_detail(token, id),
            Err(CoreError::StaleEpoch)
        ));
        assert!(matches!(
            host.search(token, "", 0, 100),
            Err(CoreError::StaleEpoch)
        ));
    }

    #[test]
    fn keyfile_only_and_combined_credentials_authenticate_and_missing_components_fail() {
        use keepass::config::{DatabaseConfig, KdfConfig};
        let KdfConfig::Argon2 { version, .. } = DatabaseConfig::default().kdf_config else {
            panic!("expected pinned KDF version");
        };
        let raw = [7u8; 32];
        let hex_key = hex::encode(raw);
        let xml_v2 = format!(
            "<KeyFile><Meta><Version>2.0</Version></Meta><Key><Data Hash=\"{}\">{hex_key}</Data></Key></KeyFile>",
            hex::encode(&sha2::Sha256::digest(raw)[..4])
        );
        for kdf in [
            KdfConfig::Aes { rounds: 10 },
            KdfConfig::Argon2 {
                memory: 65536,
                iterations: 1,
                parallelism: 1,
                version,
            },
            KdfConfig::Argon2id {
                memory: 65536,
                iterations: 1,
                parallelism: 1,
                version,
            },
        ] {
            for password in [None, Some("fixture-only"), Some("")] {
                let mut database = Database::new();
                database.config.kdf_config = kdf.clone();
                let mut key = DatabaseKey::new().with_keyfile(&mut &raw[..]).unwrap();
                if let Some(password) = password {
                    key = key.with_password(password);
                }
                let mut encrypted = vec![];
                database.save(&mut encrypted, key).unwrap();
                let host = CoreHost::default();
                assert_eq!(
                    host.unlock(&KdbxCodec, &encrypted, password.unwrap_or("")),
                    Err(CoreError::AuthenticationFailed)
                );
                for file in [&raw[..], hex_key.as_bytes(), xml_v2.as_bytes()] {
                    let token = host
                        .unlock_with_credentials(
                            &KdbxCodec,
                            &encrypted,
                            UnlockCredentials {
                                password,
                                keyfile: Some(file),
                            },
                        )
                        .unwrap();
                    host.lock(token.handle).unwrap();
                    assert_eq!(host.page(token, 0, 1).err(), Some(CoreError::StaleEpoch));
                    host.close(token.handle).unwrap();
                }
                for credentials in [
                    UnlockCredentials {
                        password,
                        keyfile: Some(&[8; 32]),
                    },
                    UnlockCredentials {
                        password: Some("wrong"),
                        keyfile: Some(&raw),
                    },
                    UnlockCredentials {
                        password: if password.is_none() { Some("") } else { None },
                        keyfile: Some(&raw),
                    },
                ] {
                    assert_eq!(
                        host.unlock_with_credentials(&KdbxCodec, &encrypted, credentials),
                        Err(CoreError::AuthenticationFailed)
                    );
                }
                assert_eq!(
                    host.unlock_with_credentials(
                        &KdbxCodec,
                        &encrypted,
                        UnlockCredentials {
                            password: None,
                            keyfile: None
                        }
                    ),
                    Err(CoreError::InvalidArgument)
                );
                assert_eq!(
                    host.unlock_with_credentials(
                        &KdbxCodec,
                        &encrypted,
                        UnlockCredentials {
                            password,
                            keyfile: Some(&[])
                        }
                    ),
                    Err(CoreError::InvalidKeyFile)
                );
            }
        }
    }

    #[test]
    fn bounded_argon2_variants_still_authenticate_real_synthetic_databases() {
        use keepass::config::{DatabaseConfig, KdfConfig};
        let KdfConfig::Argon2 { version, .. } = DatabaseConfig::default().kdf_config else {
            panic!("expected pinned codec default Argon2 version");
        };
        for kdf in [
            KdfConfig::Argon2 {
                memory: 64 * 1024,
                iterations: 1,
                parallelism: 1,
                version,
            },
            KdfConfig::Argon2id {
                memory: 64 * 1024,
                iterations: 1,
                parallelism: 1,
                version,
            },
        ] {
            let encrypted = fixture_with_kdf(kdf);
            assert_eq!(
                KdbxCodec.unlock(&encrypted, "wrong").err(),
                Some(CoreError::AuthenticationFailed)
            );
            assert!(KdbxCodec.unlock(&encrypted, "fixture-only").is_ok());
        }
    }

    #[test]
    fn excessive_kdf_is_rejected_at_unlock_before_header_authentication() {
        let mut encrypted = fixture();
        // Locate the AES rounds scalar in the actual generated header dictionary.
        let mut pos = 12;
        loop {
            let kind = encrypted[pos];
            let length =
                u32::from_le_bytes(encrypted[pos + 1..pos + 5].try_into().unwrap()) as usize;
            pos += 5;
            if kind == 11 {
                let mut entry = pos + 2;
                while encrypted[entry] != 0 {
                    let kind = encrypted[entry];
                    let key_len =
                        u32::from_le_bytes(encrypted[entry + 1..entry + 5].try_into().unwrap())
                            as usize;
                    let key_start = entry + 5;
                    let length_start = key_start + key_len;
                    let value_len = u32::from_le_bytes(
                        encrypted[length_start..length_start + 4]
                            .try_into()
                            .unwrap(),
                    ) as usize;
                    let value_start = length_start + 4;
                    if kind == 0x05 && &encrypted[key_start..length_start] == b"R" {
                        encrypted[value_start..value_start + value_len]
                            .copy_from_slice(&u64::MAX.to_le_bytes());
                        let host = CoreHost::default();
                        assert_eq!(
                            host.unlock(&KdbxCodec, &encrypted, "fixture-only"),
                            Err(CoreError::ResourceLimit)
                        );
                        return;
                    }
                    entry = value_start + value_len;
                }
                panic!("synthetic AES fixture missing rounds");
            }
            pos += length;
        }
    }

    #[test]
    fn authenticated_compression_bomb_and_oversized_field_return_resource_limit() {
        for length in [1024 * 1024 + 1, payload::MAX_PAYLOAD_BYTES + 1] {
            let mut database = Database::new();
            database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
            database
                .root_mut()
                .add_entry()
                .set_unprotected(fields::NOTES, "x".repeat(length));
            let mut encrypted = vec![];
            database
                .save(
                    &mut encrypted,
                    DatabaseKey::new().with_password("fixture-only"),
                )
                .unwrap();
            drop(database);
            assert!(encrypted.len() < MAX_DATABASE_BYTES);
            assert_eq!(
                KdbxCodec.unlock(&encrypted, "fixture-only").err(),
                Some(CoreError::ResourceLimit)
            );
            assert_eq!(
                KdbxCodec.unlock(&encrypted, "wrong").err(),
                Some(CoreError::AuthenticationFailed)
            );
        }
    }

    #[test]
    fn bounded_decompression_checks_before_callback_for_both_compression_modes() {
        use keepass::config::CompressionConfig;
        fn never_called(_: &[u8]) -> Result<(), DatabaseOpenError> {
            panic!("oversized decompression reached payload validator");
        }
        for compression in [CompressionConfig::None, CompressionConfig::GZip] {
            let mut database = Database::new();
            database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
            database.config.compression_config = compression;
            let mut encrypted = vec![];
            database
                .save(
                    &mut encrypted,
                    DatabaseKey::new().with_password("fixture-only"),
                )
                .unwrap();
            let limits = keepass::db::Kdbx4ReadLimits {
                payload_bytes: 1,
                binary_bytes: 1,
                validate_payload: &never_called,
            };
            let error = Database::parse_kdbx4_limited(
                &encrypted,
                DatabaseKey::new().with_password("fixture-only"),
                &limits,
            )
            .err()
            .unwrap();
            assert_eq!(map_error(error), CoreError::ResourceLimit);
        }
    }

    #[test]
    fn kdbx40_reaches_authentication_and_newer_minor_versions_are_refused() {
        let mut encrypted = fixture();
        encrypted[8..10].copy_from_slice(&0u16.to_le_bytes());
        // Version dispatch accepts 4.0, but mutating a version invalidates the hash.
        // Successful 4.0 reading is independently exercised with a KeePassXC fixture.
        assert_eq!(
            KdbxCodec.unlock(&encrypted, "fixture-only").err(),
            Some(CoreError::InvalidDatabase)
        );
        // An unauthenticated future version must be refused without doing KDF work.
        encrypted[8..10].copy_from_slice(&2u16.to_le_bytes());
        assert_eq!(
            KdbxCodec.unlock(&encrypted, "fixture-only").err(),
            Some(CoreError::UnsupportedFormat)
        );
    }

    #[test]
    fn real_unlock_projection_and_lock_do_not_export_secret_fields() {
        let host = CoreHost::default();
        let encrypted = fixture();
        assert_eq!(
            host.unlock(&KdbxCodec, &encrypted, "wrong"),
            Err(CoreError::AuthenticationFailed)
        );
        let token = host.unlock(&KdbxCodec, &encrypted, "fixture-only").unwrap();
        let page = host.page(token, 0, 10).unwrap();
        assert_eq!(page.total, 1);
        assert_eq!(page.entries[0].title.as_deref(), Some("Synthetic mail"));
        assert_eq!(page.entries[0].username, None);
        let json = serde_json::to_string(&page).unwrap();
        assert!(!json.contains("PRIVATE_"));
        assert!(!json.contains("password"));
        let first_id = page.entries[0].id.clone();
        assert_eq!(host.page(token, 0, 1).unwrap().entries[0].id, first_id);
        assert!(host.page(token, u64::MAX, 1).unwrap().entries.is_empty());
        host.lock(token.handle).unwrap();
        assert_eq!(host.page(token, 0, 1).err(), Some(CoreError::StaleEpoch));
    }

    #[test]
    fn truncation_and_authenticated_payload_tampering_are_rejected() {
        let mut encrypted = fixture();
        for length in [0, 1, 11, 12, encrypted.len() / 2] {
            assert!(
                KdbxCodec
                    .unlock(&encrypted[..length], "fixture-only")
                    .is_err()
            );
        }
        let end = encrypted.len() - 1;
        encrypted[end] ^= 0x80;
        assert!(KdbxCodec.unlock(&encrypted, "fixture-only").is_err());
    }
    #[test]
    fn normal_document_keeps_format_incomplete_and_never_exposes_write_permission() {
        let host = CoreHost::default();
        let token = host.unlock(&KdbxCodec, &fixture(), "fixture-only").unwrap();
        let status = host.write_status(token).unwrap();
        assert!(!status.can_save);
        assert_eq!(
            status.read_only_reasons,
            vec![
                ReadOnlyReason::WriterUnavailable,
                ReadOnlyReason::FormatNotFullyValidated,
                ReadOnlyReason::NoStorageSource
            ]
        );
    }
}
