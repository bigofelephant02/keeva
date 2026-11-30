use crate::view::otp_config;
use keepass::db::{EntryRef, fields};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use zeroize::Zeroizing;

use super::{Error, attachments::Attachment, digest};
use crate::session::totp;

const MAX_FIELD_BYTES: usize = 8192;
const MAX_NAME_BYTES: usize = 4096;
const MAX_FIELDS: usize = 128;
const MAX_ENTRY_TAGS: usize = 64;
const MAX_TAG_BYTES: usize = 128;
const MAX_TAG_PAYLOAD: usize = 2048;

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
pub enum Template {
    Login,
    SecureNote,
    BankCard,
    Identity,
    Server,
}

const STANDARD_NAMES: [&str; 5] = [
    fields::TITLE,
    fields::USERNAME,
    fields::PASSWORD,
    fields::URL,
    fields::NOTES,
];
// Reserve the standard labels for new custom keys. Imported keys keep their
// spelling and remain editable by their exact stored name.
const STANDARD_LABELS: [&str; 5] = ["标题", "用户名", "密码", "网址", "备注"];

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub enum StandardField {
    Username,
    Password,
    Url,
    Notes,
}

impl StandardField {
    const ALL: [Self; 4] = [Self::Username, Self::Password, Self::Url, Self::Notes];

    fn name(self) -> &'static str {
        match self {
            Self::Username => fields::USERNAME,
            Self::Password => fields::PASSWORD,
            Self::Url => fields::URL,
            Self::Notes => fields::NOTES,
        }
    }
}

impl Template {
    pub(super) fn key(self) -> &'static str {
        match self {
            Self::Login => "login",
            Self::SecureNote => "secureNote",
            Self::BankCard => "bankCard",
            Self::Identity => "identity",
            Self::Server => "server",
        }
    }

    fn fields(self) -> &'static [(&'static str, bool)] {
        match self {
            Self::Login => &[
                (fields::TITLE, false),
                (fields::USERNAME, false),
                (fields::PASSWORD, true),
                (fields::URL, false),
                (fields::NOTES, false),
            ],
            Self::SecureNote => &[(fields::TITLE, false), (fields::NOTES, false)],
            Self::BankCard => &[
                (fields::TITLE, false),
                ("持卡人", false),
                ("卡号", true),
                ("有效期", false),
                ("安全码", true),
                (fields::NOTES, false),
            ],
            Self::Identity => &[
                (fields::TITLE, false),
                ("姓名", false),
                ("证件号码", true),
                ("出生日期", false),
                (fields::NOTES, false),
            ],
            Self::Server => &[
                (fields::TITLE, false),
                (fields::USERNAME, false),
                (fields::PASSWORD, true),
                ("主机", false),
                ("端口", false),
                ("私钥", true),
                (fields::NOTES, false),
            ],
        }
    }

    fn from_existing(entry: &EntryRef<'_>) -> Option<Self> {
        match entry.fields.get("Keeplune.Type")?.get().as_str() {
            "login" => Some(Self::Login),
            "secureNote" => Some(Self::SecureNote),
            "bankCard" => Some(Self::BankCard),
            "identity" => Some(Self::Identity),
            "server" => Some(Self::Server),
            _ => None,
        }
    }
}

#[derive(Clone, Deserialize, Eq, PartialEq, Serialize)]
pub struct Field {
    pub name: Zeroizing<String>,
    pub value: Zeroizing<String>,
    pub protected: bool,
    pub fixed_name: bool,
}

#[derive(Clone, Deserialize, Eq, PartialEq, Serialize)]
struct RemovedRecord {
    index: usize,
    field: Field,
}

pub struct RemovedField {
    pub name: Zeroizing<String>,
    pub fixed_name: bool,
    /// Position in the original order of active and removed rows.
    pub index: usize,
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

#[derive(Serialize)]
pub enum Change {
    Undo,
    Redo,
    SetTotp(Zeroizing<String>),
    RemoveTotp,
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
                .fields()
                .iter()
                .map(|(name, protected)| blank_field(name, *protected, true))
                .collect(),
            removed: Vec::new(),
            tags: Vec::new(),
            saved_totp: SavedTotp::Absent,
            has_totp: false,
            attachments: Vec::new(),
        }
    }

    pub(super) fn existing(entry: &EntryRef<'_>, max_bytes: usize) -> Result<Self, Error> {
        let template = Template::from_existing(entry);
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
        fields.sort_by(|a, b| a.name.cmp(&b.name));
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
        Ok(Self {
            template,
            group: entry.parent().id().uuid(),
            fields,
            removed: Vec::new(),
            tags,
            saved_totp,
            has_totp,
            attachments: Attachment::originals(entry, &mut bytes, max_bytes)?,
        })
    }

    pub fn has_totp(&self) -> bool {
        self.has_totp
    }

    pub fn title_required(&self) -> bool {
        self.fields
            .iter()
            .find(|field| field.name.as_str() == fields::TITLE)
            .is_none_or(|field| field.value.trim().is_empty())
    }

    pub(super) fn fingerprint(&self, totp: &TotpEdit) -> Result<[u8; 32], Error> {
        digest(&(
            self.template,
            self.group,
            &self.fields,
            &self.tags,
            &self.saved_totp,
            self.has_totp,
            &self.attachments,
            totp,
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
        is_new: bool,
        valid_group: impl FnOnce(Uuid) -> bool,
        known_tags: impl FnOnce() -> Vec<String>,
    ) -> Result<(), Error> {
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
                self.fields.push(Field {
                    fixed_name: false,
                    name,
                    value,
                    protected,
                });
            }
            Change::AddStandardField { field } => {
                if let Some(index) = self.standard_slot(field)? {
                    self.restore_field(index)?;
                } else {
                    self.fields.push(blank_field(
                        field.name(),
                        field == StandardField::Password,
                        true,
                    ));
                }
            }
            Change::RenameField { field, name, .. } => {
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
                    self.require_custom_name(&name, Some(&field))?;
                    self.fields[index].name = name;
                }
            }
            Change::RemoveField { field } => {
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
            old.fields()
                .iter()
                .any(|(name, _)| *name == f.name.as_str())
                && new
                    .fields()
                    .iter()
                    .all(|(name, _)| *name != f.name.as_str())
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
        for (name, protected) in new.fields() {
            if !self
                .fields
                .iter()
                .chain(self.removed.iter().map(|item| &item.field))
                .any(|field| field.name.eq_ignore_ascii_case(name))
            {
                self.require_space()?;
                self.fields.push(blank_field(name, *protected, true));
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
            t.fields()
                .iter()
                .any(|(fixed, _)| name.eq_ignore_ascii_case(fixed))
        })
}

pub(super) fn reserved(name: &str) -> bool {
    otp_config(name)
        || name.eq_ignore_ascii_case("Keeplune.Type")
        || name.eq_ignore_ascii_case("Keeplune.Icon")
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
