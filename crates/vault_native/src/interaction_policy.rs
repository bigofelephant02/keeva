use crate::api::{
    BridgeDraftFieldCheck as Check, BridgeEntryTemplate as Template, BridgeTemplateField as Field,
};

pub(crate) const CLIPBOARD_LIFETIMES: [u32; 3] = [15, 30, 60];
pub(crate) const DEFAULT_CLIPBOARD_LIFETIME: u32 = 30;
pub(crate) const FIELD_REVEAL_SECONDS: u32 = 30;

pub(crate) fn template(template: Template) -> Vec<Field> {
    let fields: &[(&str, bool)] = match template {
        Template::Login => &[
            ("Title", false),
            ("UserName", false),
            ("Password", true),
            ("URL", false),
            ("Notes", false),
        ],
        Template::SecureNote => &[("Title", false), ("Notes", false)],
        Template::BankCard => &[
            ("Title", false),
            ("持卡人", false),
            ("卡号", true),
            ("有效期", false),
            ("安全码", true),
            ("Notes", false),
        ],
        Template::Identity => &[
            ("Title", false),
            ("姓名", false),
            ("证件号码", true),
            ("出生日期", false),
            ("Notes", false),
        ],
        Template::Server => &[
            ("Title", false),
            ("UserName", false),
            ("Password", true),
            ("主机", false),
            ("端口", false),
            ("私钥", true),
            ("Notes", false),
        ],
    };
    fields
        .iter()
        .map(|(name, protected)| Field {
            name: (*name).to_owned(),
            protected: *protected,
        })
        .collect()
}

pub(crate) fn draft_field(name: &str, bytes: u32, blank: bool, is_new: bool) -> Check {
    if bytes as usize > vault_domain::MAX_INTERACTIVE_FIELD_BYTES {
        Check::TooLong
    } else if name == "Title" && blank {
        Check::TitleRequired
    } else if name == "otp" && is_new && blank {
        Check::Omit
    } else {
        Check::Keep
    }
}

pub(crate) fn valid_vault_name(name: &str) -> bool {
    !name.trim().is_empty()
        && name.len() <= 4096
        && !name.bytes().any(|byte| byte < 0x20 || byte == 0x7f)
}
