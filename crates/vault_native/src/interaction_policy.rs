use crate::api::{
    BridgeDraftFieldCheck as Check, BridgeEntryTemplate as Template, BridgeTemplateField as Field,
};

pub(crate) const CLIPBOARD_LIFETIMES: [u32; 3] = [15, 30, 60];
pub(crate) const DEFAULT_CLIPBOARD_LIFETIME: u32 = 30;
pub(crate) const FIELD_REVEAL_SECONDS: u32 = 30;

pub(crate) fn history_field_requires_reveal(name: &str, protected: bool) -> bool {
    let name = name.to_lowercase();
    protected
        || matches!(name.as_str(), "password" | "totp")
        || name.starts_with("otp")
        || name.starts_with("timeotp")
}

#[cfg(test)]
#[test]
fn history_field_policy_requires_an_explicit_reveal_for_secrets() {
    for name in ["Password", "OTP", "TOTP", "OtpSeed", "TimeOtp-Secret"] {
        assert!(history_field_requires_reveal(name, false));
    }
    assert!(history_field_requires_reveal("Custom", true));
    assert!(!history_field_requires_reveal("UserName", false));
    assert!(!history_field_requires_reveal("Notes", false));
}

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
    vault_domain::input_policy::vault_name(name) == vault_domain::input_policy::Check::Valid
}
