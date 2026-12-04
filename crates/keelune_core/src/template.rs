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

impl Template {
    pub(crate) fn key(self) -> &'static str {
        match self {
            Self::Login => "login",
            Self::SecureNote => "secureNote",
            Self::BankCard => "bankCard",
            Self::Identity => "identity",
            Self::Server => "server",
        }
    }

    /// Protected type metadata must never affect public entry projections.
    pub(crate) fn from_entry(entry: &EntryRef<'_>) -> Option<Self> {
        let value = entry.fields.get("Keeplune.Type")?;
        if value.is_protected() {
            return None;
        }
        Self::from_key(value.get().as_str())
    }

    fn from_key(key: &str) -> Option<Self> {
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

    pub(crate) fn fields(self) -> &'static [(&'static str, bool)] {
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
