use keepass::db::{EntryRef, fields};
use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
pub enum Template {
    Login,
    SecureNote,
    BankCard,
    Identity,
    Server,
}

#[derive(Clone, Copy, Debug, Deserialize, Eq, PartialEq, Serialize)]
pub enum TemplateFieldKind {
    Title,
    Username,
    Password,
    Url,
    Notes,
    Cardholder,
    CardNumber,
    ExpiryDate,
    SecurityCode,
    FullName,
    IdNumber,
    BirthDate,
    Host,
    Port,
    PrivateKey,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct TemplateFieldSpec {
    pub kind: TemplateFieldKind,
    pub storage_key: &'static str,
    pub protected: bool,
}

impl TemplateFieldKind {
    /// Returns the persistent KDBX field key. Stored custom template keys stay byte-compatible.
    pub const fn storage_key(self) -> &'static str {
        match self {
            Self::Title => fields::TITLE,
            Self::Username => fields::USERNAME,
            Self::Password => fields::PASSWORD,
            Self::Url => fields::URL,
            Self::Notes => fields::NOTES,
            Self::Cardholder => "持卡人",
            Self::CardNumber => "卡号",
            Self::ExpiryDate => "有效期",
            Self::SecurityCode => "安全码",
            Self::FullName => "姓名",
            Self::IdNumber => "证件号码",
            Self::BirthDate => "出生日期",
            Self::Host => "主机",
            Self::Port => "端口",
            Self::PrivateKey => "私钥",
        }
    }

    pub fn from_storage_key(template: Option<Template>, key: &str) -> Option<Self> {
        const STANDARD: [TemplateFieldKind; 5] = [
            TemplateFieldKind::Title,
            TemplateFieldKind::Username,
            TemplateFieldKind::Password,
            TemplateFieldKind::Url,
            TemplateFieldKind::Notes,
        ];
        if let Some(kind) = STANDARD
            .into_iter()
            .find(|kind| key.eq_ignore_ascii_case(kind.storage_key()))
        {
            return Some(kind);
        }
        template.and_then(|t| {
            t.field_specs()
                .iter()
                .find(|spec| key.eq_ignore_ascii_case(spec.storage_key))
                .map(|spec| spec.kind)
        })
    }
}

const fn spec(kind: TemplateFieldKind, protected: bool) -> TemplateFieldSpec {
    TemplateFieldSpec {
        kind,
        storage_key: kind.storage_key(),
        protected,
    }
}

const LOGIN_SPECS: [TemplateFieldSpec; 5] = [
    spec(TemplateFieldKind::Title, false),
    spec(TemplateFieldKind::Username, false),
    spec(TemplateFieldKind::Password, true),
    spec(TemplateFieldKind::Url, false),
    spec(TemplateFieldKind::Notes, false),
];
const SECURE_NOTE_SPECS: [TemplateFieldSpec; 2] = [
    spec(TemplateFieldKind::Title, false),
    spec(TemplateFieldKind::Notes, false),
];
const BANK_CARD_SPECS: [TemplateFieldSpec; 6] = [
    spec(TemplateFieldKind::Title, false),
    spec(TemplateFieldKind::Cardholder, false),
    spec(TemplateFieldKind::CardNumber, true),
    spec(TemplateFieldKind::ExpiryDate, false),
    spec(TemplateFieldKind::SecurityCode, true),
    spec(TemplateFieldKind::Notes, false),
];
const IDENTITY_SPECS: [TemplateFieldSpec; 5] = [
    spec(TemplateFieldKind::Title, false),
    spec(TemplateFieldKind::FullName, false),
    spec(TemplateFieldKind::IdNumber, true),
    spec(TemplateFieldKind::BirthDate, false),
    spec(TemplateFieldKind::Notes, false),
];
const SERVER_SPECS: [TemplateFieldSpec; 7] = [
    spec(TemplateFieldKind::Title, false),
    spec(TemplateFieldKind::Username, false),
    spec(TemplateFieldKind::Password, true),
    spec(TemplateFieldKind::Host, false),
    spec(TemplateFieldKind::Port, false),
    spec(TemplateFieldKind::PrivateKey, true),
    spec(TemplateFieldKind::Notes, false),
];

impl Template {
    pub fn key(self) -> &'static str {
        match self {
            Self::Login => "login",
            Self::SecureNote => "secureNote",
            Self::BankCard => "bankCard",
            Self::Identity => "identity",
            Self::Server => "server",
        }
    }

    pub fn supports_totp(self) -> bool {
        matches!(self, Self::Login)
    }

    /// Protected type metadata must never affect public entry projections.
    pub(crate) fn from_entry(entry: &EntryRef<'_>) -> Option<Self> {
        let value = entry.fields.get("Keeplune.Type")?;
        if value.is_protected() {
            return None;
        }
        Self::from_key(value.get().as_str())
    }

    pub fn from_key(key: &str) -> Option<Self> {
        [
            Self::Login,
            Self::SecureNote,
            Self::BankCard,
            Self::Identity,
            Self::Server,
        ]
        .into_iter()
        .find(|template| template.key() == key)
    }

    pub const fn field_specs(self) -> &'static [TemplateFieldSpec] {
        match self {
            Self::Login => &LOGIN_SPECS,
            Self::SecureNote => &SECURE_NOTE_SPECS,
            Self::BankCard => &BANK_CARD_SPECS,
            Self::Identity => &IDENTITY_SPECS,
            Self::Server => &SERVER_SPECS,
        }
    }
}

pub(crate) const STANDARD_NAMES: [&str; 5] = [
    fields::TITLE,
    fields::USERNAME,
    fields::PASSWORD,
    fields::URL,
    fields::NOTES,
];

// Reserve the standard labels for new custom keys. Imported keys keep their
// spelling and remain editable by their exact stored name.
pub(crate) const STANDARD_LABELS: [&str; 5] = ["标题", "用户名", "密码", "网址", "备注"];

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub enum StandardField {
    Username,
    Password,
    Url,
    Notes,
}

impl StandardField {
    pub(crate) const ALL: [Self; 4] = [Self::Username, Self::Password, Self::Url, Self::Notes];

    pub(crate) fn name(self) -> &'static str {
        match self {
            Self::Username => fields::USERNAME,
            Self::Password => fields::PASSWORD,
            Self::Url => fields::URL,
            Self::Notes => fields::NOTES,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn template_field_specs_expose_semantic_kinds_while_preserving_kdbx_storage_keys() {
        let bank_card: Vec<_> = Template::BankCard
            .field_specs()
            .iter()
            .map(|spec| (spec.kind, spec.storage_key, spec.protected))
            .collect();
        assert_eq!(
            bank_card,
            [
                (TemplateFieldKind::Title, fields::TITLE, false),
                (TemplateFieldKind::Cardholder, "持卡人", false),
                (TemplateFieldKind::CardNumber, "卡号", true),
                (TemplateFieldKind::ExpiryDate, "有效期", false),
                (TemplateFieldKind::SecurityCode, "安全码", true),
                (TemplateFieldKind::Notes, fields::NOTES, false),
            ]
        );
        assert_eq!(
            TemplateFieldKind::from_storage_key(Some(Template::BankCard), "持卡人"),
            Some(TemplateFieldKind::Cardholder)
        );
        assert_eq!(
            TemplateFieldKind::from_storage_key(Some(Template::Identity), "证件号码"),
            Some(TemplateFieldKind::IdNumber)
        );
        assert_eq!(
            TemplateFieldKind::from_storage_key(Some(Template::Server), "私钥"),
            Some(TemplateFieldKind::PrivateKey)
        );
        assert!(Template::Login.supports_totp());
        assert!(!Template::BankCard.supports_totp());
        assert!(!Template::SecureNote.supports_totp());
        assert!(!Template::Identity.supports_totp());
        assert!(!Template::Server.supports_totp());
    }
}
