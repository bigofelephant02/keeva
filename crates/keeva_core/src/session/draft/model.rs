pub(super) use crate::view::reserved_field as reserved;
use keepass::db::{EntryRef, fields};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use zeroize::Zeroizing;

use super::{Error, attachments::Attachment, digest};
use crate::{
    session::totp,
    template::{STANDARD_LABELS, STANDARD_NAMES},
};

pub use crate::template::{StandardField, Template, TemplateFieldKind, TemplateFieldSpec};

const MAX_FIELD_BYTES: usize = 8192;
const MAX_NAME_BYTES: usize = 4096;
const MAX_FIELDS: usize = 128;
const MAX_ENTRY_TAGS: usize = 64;
const MAX_TAG_BYTES: usize = 128;
const MAX_TAG_PAYLOAD: usize = 2048;

#[derive(Clone, Deserialize, Eq, PartialEq, Serialize)]
pub struct Field {
    pub name: Zeroizing<String>,
    pub value: Zeroizing<String>,
    pub protected: bool,
    pub fixed_name: bool,
}

impl Field {
    pub fn role(&self) -> crate::view::FieldRole {
        crate::view::FieldRole::from_name(self.name.as_str())
    }

    /// True if this field must be treated as sensitive/secret in editors and projections.
    pub fn is_secret(&self) -> bool {
        self.protected || self.role() == crate::view::FieldRole::Password
    }

    pub fn template_field_kind(&self, template: Option<Template>) -> Option<TemplateFieldKind> {
        TemplateFieldKind::from_storage_key(template, self.name.as_str())
    }
}

#[derive(Clone, Deserialize, Eq, PartialEq, Serialize)]
struct RemovedRecord {
    index: usize,
    field: Field,
}

#[derive(Eq, PartialEq)]
pub struct RemovedField {
    pub name: Zeroizing<String>,
    pub fixed_name: bool,
    /// Position in the original order of active and removed rows.
    pub index: usize,
}

impl RemovedField {
    pub fn role(&self) -> crate::view::FieldRole {
        crate::view::FieldRole::from_name(self.name.as_str())
    }

    pub fn template_field_kind(&self, template: Option<Template>) -> Option<TemplateFieldKind> {
        TemplateFieldKind::from_storage_key(template, self.name.as_str())
    }
}

fn blank_field(name: &str, protected: bool, fixed_name: bool) -> Field {
    Field {
        name: Zeroizing::new(name.to_owned()),
        value: Zeroizing::new(String::new()),
        protected,
        fixed_name,
    }
}

/// The model contains only editable data. Auxiliary KDBX fields and metadata
/// stay in the authenticated source. A later save applies only accepted changes.
#[derive(Clone, Deserialize, Eq, PartialEq, Serialize)]
pub struct Form {
    pub template: Option<Template>,
    pub group: Uuid,
    pub fields: Vec<Field>,
    removed: Vec<RemovedRecord>,
    pub tags: Vec<Zeroizing<String>>,
    saved_totp: SavedTotp,
    has_totp: bool,
    saved_passkey: Option<crate::passkey::PasskeySummary>,
    passkey: Option<crate::passkey::PasskeySummary>,
    pub attachments: Vec<Attachment>,
}

#[derive(Clone, Deserialize, Eq, PartialEq, Serialize)]
enum SavedTotp {
    Absent,
    Configured,
    Unrecognized,
}

#[derive(Clone, Default, Deserialize, Eq, PartialEq, Serialize)]
pub(super) enum TotpEdit {
    #[default]
    Unchanged,
    Set(Zeroizing<String>),
    Remove,
}

#[derive(Clone, Default, Deserialize, Eq, PartialEq, Serialize)]
pub(super) enum PasskeyEdit {
    #[default]
    Unchanged,
    Remove,
}

#[derive(Serialize)]
pub enum Change {
    Undo,
    Redo,
    SetTotp(Zeroizing<String>),
    RemoveTotp,
    RemovePasskey,
    RemoveAttachment(String),
    SetValue {
        field: String,
        value: Zeroizing<String>,
        edit_group: Option<u64>,
    },
    SetProtection {
        field: String,
        protected: bool,
    },
    AddField {
        name: Zeroizing<String>,
        value: Zeroizing<String>,
        protected: bool,
    },
    AddStandardField {
        field: StandardField,
    },
    RenameField {
        field: String,
        name: Zeroizing<String>,
        edit_group: Option<u64>,
    },
    RemoveField {
        field: String,
    },
    RestoreField {
        field: String,
    },
    SetGroup(Uuid),
    SetTags(Vec<Zeroizing<String>>),
    SetTemplate {
        template: Template,
        confirmed: bool,
    },
}

impl Form {
    pub(super) fn new(template: Template, group: Uuid) -> Self {
        Self {
            template: Some(template),
            group,
            fields: template
                .field_specs()
                .iter()
                .map(|spec| blank_field(spec.storage_key, spec.protected, true))
                .collect(),
            removed: Vec::new(),
            tags: Vec::new(),
            saved_totp: SavedTotp::Absent,
            has_totp: false,
            saved_passkey: None,
            passkey: None,
            attachments: Vec::new(),
        }
    }

    pub(super) fn existing(entry: &EntryRef<'_>, max_bytes: usize) -> Result<Self, Error> {
        let template = Template::from_entry(entry);
        let mut fields = Vec::new();
        let mut bytes = 0_usize;
        for (name, value) in &entry.fields {
            if reserved(name) {
                continue;
            }
            bytes = bytes
                .checked_add(name.len().saturating_add(value.get().len()))
                .filter(|total| *total <= max_bytes)
                .ok_or(Error::Limit)?;
            if fields.len() == MAX_FIELDS {
                return Err(Error::Limit);
            }
            fields.push(Field {
                name: Zeroizing::new(name.clone()),
                value: Zeroizing::new(value.get().clone()),
                protected: value.is_protected(),
                fixed_name: fixed_name(name, template),
            });
        }
        if !fields.iter().any(|f| f.name.as_str() == fields::TITLE) {
            if fields.len() == MAX_FIELDS {
                return Err(Error::Limit);
            }
            fields.push(blank_field(fields::TITLE, false, true));
        }
        fields.sort_by(|a, b| crate::view::compare_field_names(&a.name, &b.name));
        if entry.tags.len() > MAX_ENTRY_TAGS {
            return Err(Error::Limit);
        }
        let mut tags = Vec::new();
        for tag in &entry.tags {
            bytes = bytes
                .checked_add(tag.len())
                .filter(|sum| *sum <= max_bytes)
                .ok_or(Error::Limit)?;
            tags.push(Zeroizing::new(tag.clone()));
        }
        let saved_totp = match entry.fields.get(totp::FIELD) {
            Some(value) if totp::accepts_configuration(value.get()) => SavedTotp::Configured,
            Some(_) => SavedTotp::Unrecognized,
            None => SavedTotp::Absent,
        };
        let has_totp = matches!(saved_totp, SavedTotp::Configured);
        let saved_passkey = crate::passkey::read_summary(entry);
        let passkey = saved_passkey.clone();
        Ok(Self {
            template,
            group: entry.parent().id().uuid(),
            fields,
            removed: Vec::new(),
            tags,
            saved_totp,
            has_totp,
            saved_passkey,
            passkey,
            attachments: Attachment::originals(entry, &mut bytes, max_bytes)?,
        })
    }

    pub(super) fn ensure_totp_editable(&self) -> Result<(), Error> {
        if matches!(self.saved_totp, SavedTotp::Unrecognized) {
            return Err(Error::UnrecognizedTotp);
        }
        Ok(())
    }

    pub(super) fn set_totp_uri(
        &mut self,
        uri: Zeroizing<String>,
        edit: &mut TotpEdit,
    ) -> Result<(), Error> {
        self.ensure_totp_editable()?;
        if !totp::accepts_configuration(&uri) {
            return Err(Error::InvalidTotp);
        }
        self.has_totp = true;
        *edit = TotpEdit::Set(uri);
        Ok(())
    }

    pub fn has_totp(&self) -> bool {
        self.has_totp
    }

    pub fn passkey(&self) -> Option<&crate::passkey::PasskeySummary> {
        self.passkey.as_ref()
    }

    pub fn supports_totp(&self) -> bool {
        self.template.unwrap_or(Template::Login).supports_totp() || self.has_totp
    }

    pub fn title_required(&self) -> bool {
        self.fields
            .iter()
            .find(|field| field.name.as_str() == fields::TITLE)
            .is_none_or(|field| field.value.trim().is_empty())
    }

    pub(super) fn fingerprint(
        &self,
        totp: &TotpEdit,
        passkey: &PasskeyEdit,
    ) -> Result<[u8; 32], Error> {
        digest(&(
            self.template,
            self.group,
            &self.fields,
            &self.tags,
            &self.saved_totp,
            self.has_totp,
            &self.saved_passkey,
            &self.passkey,
            &self.attachments,
            totp,
            passkey,
        ))
    }

    pub(super) fn available_standard_fields(&self) -> Vec<StandardField> {
        StandardField::ALL
            .into_iter()
            .filter(|field| self.standard_slot(*field).is_ok())
            .collect()
    }

    pub(super) fn take_removed_fields(&mut self) -> Vec<RemovedField> {
        std::mem::take(&mut self.removed)
            .into_iter()
            .map(|item| RemovedField {
                index: item.index,
                name: item.field.name,
                fixed_name: item.field.fixed_name,
            })
            .collect()
    }

    pub(super) fn apply(
        &mut self,
        change: Change,
        totp_edit: &mut TotpEdit,
        passkey_edit: &mut PasskeyEdit,
        is_new: bool,
        valid_group: impl FnOnce(Uuid) -> bool,
        known_tags: impl FnOnce() -> Vec<String>,
    ) -> Result<Option<Zeroizing<String>>, Error> {
        let mut added = None;
        match change {
            Change::Undo | Change::Redo => unreachable!("history applies to the whole draft"),
            Change::SetTotp(input) => {
                if matches!(self.saved_totp, SavedTotp::Unrecognized) {
                    return Err(Error::UnrecognizedTotp);
                }
                let uri = totp::prepare_configuration(&input).ok_or(Error::InvalidTotp)?;
                self.has_totp = true;
                *totp_edit = TotpEdit::Set(uri);
            }
            Change::RemoveTotp => {
                self.has_totp = false;
                *totp_edit = if matches!(self.saved_totp, SavedTotp::Configured) {
                    TotpEdit::Remove
                } else {
                    TotpEdit::Unchanged
                };
            }
            Change::RemovePasskey => {
                self.passkey = None;
                *passkey_edit = if self.saved_passkey.is_some() {
                    PasskeyEdit::Remove
                } else {
                    PasskeyEdit::Unchanged
                };
            }
            Change::RemoveAttachment(name) => {
                let index = self
                    .attachments
                    .iter()
                    .position(|item| item.name.as_str() == name)
                    .ok_or(Error::NoSuchAttachment)?;
                self.attachments.remove(index);
            }
            Change::SetValue { field, value, .. } => {
                self.set_value(&field, value)?;
            }
            Change::SetProtection { field, protected } => {
                self.field_mut(&field)?.protected = protected;
            }
            Change::AddField {
                name,
                value,
                protected,
            } => {
                validate_name(&name)?;
                validate_value(&value)?;
                self.require_custom_name(&name, None)?;
                self.require_space()?;
                added = Some(name.clone());
                self.fields.push(Field {
                    fixed_name: false,
                    name,
                    value,
                    protected,
                });
            }
            Change::AddStandardField { field } => {
                added = Some(self.add_standard_field(field)?);
            }
            Change::RenameField { field, name, .. } => {
                self.rename_field(&field, name)?;
            }
            Change::RemoveField { field } => {
                self.remove_field(&field)?;
            }
            Change::RestoreField { field } => {
                let index = self
                    .removed
                    .iter()
                    .position(|item| item.field.name.as_str() == field)
                    .ok_or(Error::NoSuchField)?;
                self.restore_field(index)?;
            }
            Change::SetGroup(group) => {
                if !valid_group(group) {
                    return Err(Error::InvalidGroup);
                }
                self.group = group;
            }
            Change::SetTags(tags) => self.tags = normalize_tags(tags, &known_tags())?,
            Change::SetTemplate {
                template,
                confirmed,
            } => {
                if !is_new {
                    return Err(Error::TemplateForExisting);
                }
                self.change_template(template, confirmed)?;
            }
        }
        Ok(added)
    }

    fn add_standard_field(&mut self, field: StandardField) -> Result<Zeroizing<String>, Error> {
        if let Some(index) = self.standard_slot(field)? {
            let name = self.removed[index].field.name.clone();
            self.restore_field(index)?;
            Ok(name)
        } else {
            let added = blank_field(field.name(), field == StandardField::Password, true);
            let name = added.name.clone();
            self.fields.push(added);
            Ok(name)
        }
    }

    fn rename_field(&mut self, field: &str, name: Zeroizing<String>) -> Result<(), Error> {
        let index = self
            .fields
            .iter()
            .position(|item| item.name.as_str() == field)
            .ok_or(Error::NoSuchField)?;
        if self.fields[index].fixed_name {
            return Err(Error::FixedFieldName);
        }
        if self.fields[index].name != name {
            validate_name(&name)?;
            self.require_custom_name(&name, Some(field))?;
            self.fields[index].name = name;
        }
        Ok(())
    }

    fn remove_field(&mut self, field: &str) -> Result<(), Error> {
        if field == fields::TITLE {
            return Err(Error::TitleRequired);
        }
        let active_index = self
            .fields
            .iter()
            .position(|f| f.name.as_str() == field)
            .ok_or(Error::NoSuchField)?;
        let mut index = active_index;
        for item in &self.removed {
            if item.index > index {
                break;
            }
            index += 1;
        }
        let insertion = self.removed.partition_point(|item| item.index < index);
        self.removed.insert(
            insertion,
            RemovedRecord {
                index,
                field: self.fields.remove(active_index),
            },
        );
        Ok(())
    }

    pub(super) fn set_value(&mut self, field: &str, value: Zeroizing<String>) -> Result<(), Error> {
        validate_value(&value)?;
        self.field_mut(field)?.value = value;
        Ok(())
    }

    fn field_mut(&mut self, field: &str) -> Result<&mut Field, Error> {
        self.fields
            .iter_mut()
            .find(|f| f.name.as_str() == field)
            .ok_or(Error::NoSuchField)
    }

    fn require_unique(&self, candidate: &str, except: Option<&str>) -> Result<(), Error> {
        let folded = candidate.to_lowercase();
        if self
            .fields
            .iter()
            .any(|field| Some(field.name.as_str()) != except && field.name.to_lowercase() == folded)
        {
            return Err(Error::DuplicateField);
        }
        Ok(())
    }

    fn require_custom_name(&self, name: &str, except: Option<&str>) -> Result<(), Error> {
        if fixed_name(name, self.template) || STANDARD_LABELS.contains(&name) {
            return Err(Error::DuplicateField);
        }
        self.require_unique(name, except)?;
        let folded = name.to_lowercase();
        if self
            .removed
            .iter()
            .any(|item| item.field.name.to_lowercase() == folded)
        {
            return Err(Error::DuplicateField);
        }
        Ok(())
    }

    fn require_space(&self) -> Result<(), Error> {
        if self.fields.len() + self.removed.len() >= MAX_FIELDS {
            return Err(Error::Limit);
        }
        Ok(())
    }

    fn standard_slot(&self, field: StandardField) -> Result<Option<usize>, Error> {
        let name = field.name();
        self.require_unique(name, None)?;
        let mut matching = self.removed.iter().enumerate().filter_map(|(index, item)| {
            item.field.name.eq_ignore_ascii_case(name).then_some(index)
        });
        let index = matching.next();
        if matching.next().is_some() {
            return Err(Error::DuplicateField);
        }
        if index.is_none() {
            self.require_space()?;
        }
        Ok(index)
    }

    fn restore_field(&mut self, removed_index: usize) -> Result<(), Error> {
        self.require_unique(&self.removed[removed_index].field.name, None)?;
        let item = self.removed.remove(removed_index);
        self.fields.insert(item.index - removed_index, item.field);
        Ok(())
    }

    fn change_template(&mut self, new: Template, confirmed: bool) -> Result<(), Error> {
        let old = self.template.unwrap_or(Template::Login);
        if old == new {
            return Ok(());
        }
        let disappears = |f: &Field| {
            old.field_specs()
                .iter()
                .any(|spec| spec.storage_key == f.name.as_str())
                && new
                    .field_specs()
                    .iter()
                    .all(|spec| spec.storage_key != f.name.as_str())
        };
        if !confirmed {
            let lost: Vec<_> = self
                .fields
                .iter()
                .filter(|f| disappears(f) && !f.value.trim().is_empty())
                .map(|f| Zeroizing::new(f.name.as_str().to_owned()))
                .collect();
            if !lost.is_empty() {
                return Err(Error::TemplateWouldRemoveFields(lost));
            }
        }
        let mut slots: Vec<_> = std::mem::take(&mut self.fields)
            .into_iter()
            .map(|field| (field, false))
            .collect();
        for item in std::mem::take(&mut self.removed) {
            slots.insert(item.index, (item.field, true));
        }
        for (field, removed) in slots.into_iter().filter(|(field, _)| !disappears(field)) {
            if removed {
                self.removed.push(RemovedRecord {
                    index: self.fields.len() + self.removed.len(),
                    field,
                });
            } else {
                self.fields.push(field);
            }
        }
        for spec in new.field_specs() {
            if !self
                .fields
                .iter()
                .chain(self.removed.iter().map(|item| &item.field))
                .any(|field| field.name.eq_ignore_ascii_case(spec.storage_key))
            {
                self.require_space()?;
                self.fields
                    .push(blank_field(spec.storage_key, spec.protected, true));
            }
        }
        for field in self
            .fields
            .iter_mut()
            .chain(self.removed.iter_mut().map(|item| &mut item.field))
        {
            field.fixed_name = fixed_name(&field.name, Some(new));
        }
        self.template = Some(new);
        Ok(())
    }
}

fn fixed_name(name: &str, template: Option<Template>) -> bool {
    STANDARD_NAMES
        .iter()
        .any(|standard| name.eq_ignore_ascii_case(standard))
        || template.is_some_and(|t| {
            t.field_specs()
                .iter()
                .any(|spec| name.eq_ignore_ascii_case(spec.storage_key))
        })
}

fn validate_name(name: &str) -> Result<(), Error> {
    if name.trim() != name
        || name.is_empty()
        || name.chars().any(char::is_control)
        || reserved(name)
    {
        return Err(Error::InvalidFieldName);
    }
    if name.len() > MAX_NAME_BYTES {
        return Err(Error::Limit);
    }
    Ok(())
}

fn validate_value(value: &str) -> Result<(), Error> {
    if value.len() > MAX_FIELD_BYTES {
        return Err(Error::Limit);
    }
    if value.contains('\0') {
        return Err(Error::InvalidFieldValue);
    }
    Ok(())
}

fn normalize_tags(
    raw: Vec<Zeroizing<String>>,
    known: &[String],
) -> Result<Vec<Zeroizing<String>>, Error> {
    if raw.len() > MAX_ENTRY_TAGS {
        return Err(Error::Limit);
    }
    let mut tags: Vec<Zeroizing<String>> = Vec::new();
    let mut bytes = 0_usize;
    for tag in raw {
        let name = tag.trim();
        if name.is_empty() || name.chars().any(char::is_control) {
            return Err(Error::InvalidTag);
        }
        if name.len() > MAX_TAG_BYTES {
            return Err(Error::Limit);
        }
        let folded = Zeroizing::new(name.to_lowercase());
        if tags
            .iter()
            .any(|value| value.to_lowercase() == folded.as_str())
        {
            continue;
        }
        let canonical = known
            .iter()
            .find(|candidate| candidate.to_lowercase() == folded.as_str())
            .map(String::as_str)
            .unwrap_or(name);
        bytes = bytes
            .checked_add(canonical.len())
            .filter(|total| *total <= MAX_TAG_PAYLOAD)
            .ok_or(Error::Limit)?;
        tags.push(Zeroizing::new(canonical.to_owned()));
    }
    Ok(tags)
}
