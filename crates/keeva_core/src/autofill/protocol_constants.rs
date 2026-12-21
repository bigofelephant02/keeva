//! Zero-dependency protocol constants and pure form/input validators shared
//! between `keeva_core` and the Chrome extension WebAssembly module.

use std::fmt::Write as _;
use std::sync::LazyLock;

pub const MAX_NOISE_BYTES: usize = 65_535;
pub const MAX_NOISE_PLAINTEXT_BYTES: usize = MAX_NOISE_BYTES - 16;
pub const MAX_NOISE_BASE64URL_BYTES: usize = MAX_NOISE_BYTES.div_ceil(3) * 4;
pub const MAX_IPC_BYTES: usize = 96 * 1024;
pub const MAX_CAPTURE_BYTES: usize = 2 * 1024 * 1024;
pub const CHUNK_BYTES: usize = 32_768;
pub const MAX_CHUNKS: u32 = 64;
pub const MAX_URL_BYTES: usize = 2048;
pub const MAX_EDGE_PX: u32 = 2048;
pub const CAPABILITY_MASK: u32 = 63;

pub const CONNECT_TIMEOUT_MS: u64 = 15_000;
pub const ENROLLMENT_TIMEOUT_MS: u64 = 90_000;
pub const REQUEST_LIFETIME_MS: u64 = 60_000;
pub const UPLOAD_TIMEOUT_MS: u64 = 15_000;

pub const TOTP_MIN_DIGITS: usize = 6;
pub const TOTP_MAX_DIGITS: usize = 8;
pub const MAX_PENDING_REQUESTS: usize = 64;

pub const EXTENSION_ORIGIN: &str = "chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/";
pub const NATIVE_HOST: &str = "tech.taicheng.keeva";

pub const COLOR_STYLES: &[&str] = &["ocean", "violet", "emerald", "terracotta", "amber", "berry"];
pub const APPEARANCE_MODES: &[&str] = &["system", "light", "dark"];
pub const ICON_PACKS: &[&str] = &["mingcute", "solar", "phosphor", "hugeicons"];
pub const SURFACE_MATERIALS: &[&str] = &["liquid", "standard"];

pub const FIELD_SETS: &[(&str, &[&str])] = &[
    ("username", &["username"]),
    ("password", &["password"]),
    ("usernamePassword", &["username", "password"]),
    ("totp", &["totp"]),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FormFieldRole {
    Username,
    Password,
    Totp,
}

impl FormFieldRole {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Username => "username",
            Self::Password => "password",
            Self::Totp => "totp",
        }
    }
}

pub fn is_valid_totp_code(code: &str) -> bool {
    let bytes = code.as_bytes();
    (TOTP_MIN_DIGITS..=TOTP_MAX_DIGITS).contains(&bytes.len())
        && bytes.iter().all(u8::is_ascii_digit)
}

pub fn is_valid_page_url(page_url: &str) -> bool {
    if page_url.is_empty()
        || page_url.len() > MAX_URL_BYTES
        || page_url.chars().any(char::is_control)
    {
        return false;
    }
    let trimmed = page_url.trim();
    let Some((scheme, rest)) = trimmed.split_once("://") else {
        return false;
    };
    if !(scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https")) {
        return false;
    }
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    !authority.is_empty()
        && !authority.contains(['@', '\\'])
        && !authority.chars().any(char::is_whitespace)
        && valid_authority_host(authority)
}

fn valid_authority_host(authority: &str) -> bool {
    if let Some(after_open) = authority.strip_prefix('[') {
        let Some((host, after_close)) = after_open.split_once(']') else {
            return false;
        };
        if host.is_empty() {
            return false;
        }
        return match after_close {
            "" => true,
            port_part => port_part.strip_prefix(':').is_some_and(valid_optional_port),
        };
    }
    match authority.split_once(':') {
        Some((host, port)) => !host.is_empty() && !port.contains(':') && valid_optional_port(port),
        None => true,
    }
}

fn valid_optional_port(port: &str) -> bool {
    port.is_empty() || port.parse::<u16>().is_ok_and(|value| value != 0)
}

fn is_separator(ch: char) -> bool {
    // Match JS `[\s_-]` including Unicode whitespace and BOM.
    ch.is_whitespace() || ch == '\u{feff}' || matches!(ch, '_' | '-')
}

fn skip_separators(text: &str) -> &str {
    text.trim_start_matches(is_separator)
}

fn strip_ascii_prefix<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    debug_assert!(prefix.is_ascii());
    let bytes = text.as_bytes();
    let pbytes = prefix.as_bytes();
    if bytes.len() >= pbytes.len() && bytes[..pbytes.len()].eq_ignore_ascii_case(pbytes) {
        // Every byte matched in `prefix` is ASCII, so `pbytes.len()` is a UTF-8 char boundary.
        Some(&text[pbytes.len()..])
    } else {
        None
    }
}

fn matches_separated_pair(text: &str, first: &str, second: &str) -> bool {
    strip_ascii_prefix(text, first)
        .is_some_and(|rest| strip_ascii_prefix(skip_separators(rest), second).is_some())
}

fn matches_separated_optional(text: &str, first: &str, optionals: &[&str], last: &str) -> bool {
    let Some(after_first) = strip_ascii_prefix(text, first) else {
        return false;
    };
    let rest = skip_separators(after_first);
    if strip_ascii_prefix(rest, last).is_some() {
        return true;
    }
    optionals.iter().any(|opt| {
        strip_ascii_prefix(rest, opt)
            .is_some_and(|after_opt| strip_ascii_prefix(skip_separators(after_opt), last).is_some())
    })
}

pub fn is_login_description(description: &str) -> bool {
    for (idx, _) in description.char_indices() {
        let sub = &description[idx..];
        if matches_separated_pair(sub, "sign", "in")
            || matches_separated_pair(sub, "log", "in")
            || sub.starts_with("登录")
            || sub.starts_with("登入")
        {
            return true;
        }
    }
    false
}

pub fn is_non_login_description(description: &str) -> bool {
    const SIMPLE_ASCII: &[&str] = &[
        "register",
        "registration",
        "subscribe",
        "newsletter",
        "checkout",
        "shipping",
    ];
    const SIMPLE_CJK: &[&str] = &[
        "订阅",
        "订购",
        "注册",
        "註冊",
        "创建账号",
        "修改密码",
        "重置密码",
        "更改密碼",
        "忘记密码",
    ];
    const PASSWORD_PREFIXES: &[&str] = &["change", "reset", "forgot", "recover", "update"];

    for (idx, _) in description.char_indices() {
        let sub = &description[idx..];
        if SIMPLE_ASCII
            .iter()
            .any(|word| strip_ascii_prefix(sub, word).is_some())
            || SIMPLE_CJK.iter().any(|word| sub.starts_with(word))
            || matches_separated_pair(sub, "sign", "up")
            || matches_separated_pair(sub, "contact", "us")
            || matches_separated_optional(sub, "create", &["an", "a"], "account")
            || PASSWORD_PREFIXES
                .iter()
                .any(|prefix| matches_separated_optional(sub, prefix, &["your"], "password"))
        {
            return true;
        }
    }
    false
}

const DISALLOWED_AUTOCOMPLETE_PREFIXES: &[&str] =
    &["cc-", "address-", "bday-", "honorific-", "transaction-"];

const DISALLOWED_AUTOCOMPLETE_EXACT: &[&str] = &[
    "billing",
    "shipping",
    "name",
    "given-name",
    "additional-name",
    "family-name",
    "nickname",
    "organization-title",
    "organization",
    "street-address",
    "country",
    "country-name",
    "postal-code",
    "bday",
    "sex",
    "url",
    "photo",
    "language",
    "impp",
    "search",
];

const USERNAME_POSITIVE_WORDS: &[&str] = &[
    "user",
    "username",
    "userid",
    "uname",
    "login",
    "loginid",
    "loginname",
    "signin",
    "email",
    "mail",
    "account",
    "acct",
    "identifier",
    "uid",
    "phone",
    "mobile",
    "tel",
    "cellphone",
    "member",
    "passport",
    "handle",
];

const USERNAME_POSITIVE_CJK: &[&str] =
    &["账号", "帐号", "用户名", "邮箱", "手机号", "手机", "登录名"];

const USERNAME_NEGATIVE_WORDS: &[&str] = &[
    "search",
    "query",
    "keyword",
    "keywords",
    "filter",
    "captcha",
    "verify",
    "vcode",
    "smscode",
    "sms",
    "otp",
    "totp",
    "2fa",
    "mfa",
    "coupon",
    "promo",
    "voucher",
    "zip",
    "zipcode",
    "postal",
    "postcode",
    "address",
    "street",
    "city",
    "state",
    "country",
    "card",
    "cvv",
    "cvc",
    "iban",
    "comment",
    "message",
    "subject",
    "title",
    "firstname",
    "lastname",
    "givenname",
    "familyname",
    "fullname",
    "company",
    "organization",
    "org",
];

const USERNAME_NEGATIVE_CJK: &[&str] = &[
    "搜索",
    "查找",
    "筛选",
    "验证码",
    "校验码",
    "图形码",
    "动态码",
    "优惠",
    "地址",
    "邮编",
    "银行卡",
    "姓名",
    "昵称",
];

const OTP_POSITIVE_WORDS: &[&str] = &[
    "otp",
    "totp",
    "2fa",
    "mfa",
    "twofactor",
    "authcode",
    "authenticator",
    "googlecode",
    "mfacode",
    "otpcode",
];

const OTP_POSITIVE_CJK: &[&str] = &["动态码", "动态口令", "双因素", "两步验证", "身份验证器"];

const OTP_NEGATIVE_WORDS: &[&str] = &[
    "captcha", "img", "image", "pic", "postal", "postcode", "zip", "zipcode", "coupon", "promo",
    "referral", "invite", "country", "area", "currency", "product", "order",
];

const OTP_NEGATIVE_CJK: &[&str] = &["图形", "图片", "邮编", "区号", "优惠", "邀请"];

fn contains_ascii_word(text: &str, words: &[&str]) -> bool {
    let bytes = text.as_bytes();
    let mut start = 0;
    while start < bytes.len() {
        while start < bytes.len() && !bytes[start].is_ascii_alphanumeric() {
            start += 1;
        }
        let mut end = start;
        while end < bytes.len() && bytes[end].is_ascii_alphanumeric() {
            end += 1;
        }
        if end > start {
            let word = &text[start..end];
            if words
                .iter()
                .any(|candidate| word.eq_ignore_ascii_case(candidate))
            {
                return true;
            }
        }
        start = end;
    }
    false
}

fn contains_any_substr(text: &str, needles: &[&str]) -> bool {
    needles.iter().any(|needle| text.contains(needle))
}

pub fn is_disallowed_autocomplete_token(token: &str) -> bool {
    DISALLOWED_AUTOCOMPLETE_PREFIXES
        .iter()
        .any(|prefix| strip_ascii_prefix(token, prefix).is_some())
        || DISALLOWED_AUTOCOMPLETE_EXACT
            .iter()
            .any(|exact| token.eq_ignore_ascii_case(exact))
}

pub fn is_negative_username_hint(hint: &str) -> bool {
    contains_ascii_word(hint, USERNAME_NEGATIVE_WORDS)
        || contains_any_substr(hint, USERNAME_NEGATIVE_CJK)
}

pub fn is_login_field_name(name: &str) -> bool {
    if is_negative_username_hint(name) {
        return false;
    }
    contains_ascii_word(name, USERNAME_POSITIVE_WORDS)
        || contains_any_substr(name, USERNAME_POSITIVE_CJK)
}

pub fn is_otp_field_hint(hint: &str) -> bool {
    if contains_ascii_word(hint, OTP_NEGATIVE_WORDS) || contains_any_substr(hint, OTP_NEGATIVE_CJK)
    {
        return false;
    }
    contains_ascii_word(hint, OTP_POSITIVE_WORDS) || contains_any_substr(hint, OTP_POSITIVE_CJK)
}

pub fn classify_field_role(
    field_type: &str,
    autocomplete: &str,
    name_or_id: &str,
    description: &str,
) -> Option<FormFieldRole> {
    if is_non_login_description(description) {
        return None;
    }
    let mut has_username = false;
    let mut has_current_password = false;
    let mut has_new_password = false;
    let mut has_one_time_code = false;
    let mut has_email = false;
    for token in autocomplete.split_whitespace() {
        if strip_ascii_prefix(token, "section-").is_some() || token.eq_ignore_ascii_case("webauthn")
        {
            continue;
        }
        if is_disallowed_autocomplete_token(token) {
            return None;
        }
        if token.eq_ignore_ascii_case("username") {
            has_username = true;
        } else if token.eq_ignore_ascii_case("current-password") {
            has_current_password = true;
        } else if token.eq_ignore_ascii_case("new-password") {
            has_new_password = true;
        } else if token.eq_ignore_ascii_case("one-time-code") {
            has_one_time_code = true;
        } else if token.eq_ignore_ascii_case("email") {
            has_email = true;
        }
    }
    let login = is_login_description(description);
    if field_type == "password" {
        if has_one_time_code && !has_current_password && !has_new_password {
            return Some(FormFieldRole::Totp);
        }
        if has_new_password && !has_current_password {
            return login.then_some(FormFieldRole::Password);
        }
        return Some(FormFieldRole::Password);
    }
    let is_text_type = matches!(field_type, "text" | "email" | "tel");
    if is_text_type || field_type == "number" {
        if has_one_time_code {
            return Some(FormFieldRole::Totp);
        }
        if is_otp_field_hint(name_or_id) && login {
            return Some(FormFieldRole::Totp);
        }
        if is_text_type {
            if has_username {
                return Some(FormFieldRole::Username);
            }
            if !is_negative_username_hint(name_or_id)
                && login
                && (field_type == "email" || has_email || is_login_field_name(name_or_id))
            {
                return Some(FormFieldRole::Username);
            }
        }
    }
    None
}

fn push_json_str(out: &mut String, value: &str) {
    out.push('"');
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

fn push_json_str_array(out: &mut String, items: &[&str]) {
    out.push('[');
    for (idx, item) in items.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        push_json_str(out, item);
    }
    out.push(']');
}

fn build_protocol_config_json() -> String {
    let mut out = String::with_capacity(1024);
    let _ = write!(
        out,
        "{{\"MAX_NOISE_BYTES\":{MAX_NOISE_BYTES},\
        \"MAX_NOISE_PLAINTEXT_BYTES\":{MAX_NOISE_PLAINTEXT_BYTES},\
        \"MAX_NOISE_BASE64URL_BYTES\":{MAX_NOISE_BASE64URL_BYTES},\
        \"MAX_IPC_BYTES\":{MAX_IPC_BYTES},\
        \"MAX_CAPTURE_BYTES\":{MAX_CAPTURE_BYTES},\
        \"CHUNK_BYTES\":{CHUNK_BYTES},\
        \"MAX_CHUNKS\":{MAX_CHUNKS},\
        \"MAX_URL_BYTES\":{MAX_URL_BYTES},\
        \"MAX_EDGE_PX\":{MAX_EDGE_PX},\
        \"CAPABILITY_MASK\":{CAPABILITY_MASK},\
        \"CONNECT_TIMEOUT_MS\":{CONNECT_TIMEOUT_MS},\
        \"ENROLLMENT_TIMEOUT_MS\":{ENROLLMENT_TIMEOUT_MS},\
        \"REQUEST_LIFETIME_MS\":{REQUEST_LIFETIME_MS},\
        \"UPLOAD_TIMEOUT_MS\":{UPLOAD_TIMEOUT_MS},\
        \"TOTP_MIN_DIGITS\":{TOTP_MIN_DIGITS},\
        \"TOTP_MAX_DIGITS\":{TOTP_MAX_DIGITS},\
        \"MAX_PENDING_REQUESTS\":{MAX_PENDING_REQUESTS},\
        \"EXTENSION_ORIGIN\":"
    );
    push_json_str(&mut out, EXTENSION_ORIGIN);
    out.push_str(",\"NATIVE_HOST\":");
    push_json_str(&mut out, NATIVE_HOST);
    out.push_str(",\"APPEARANCE_SETTINGS\":{\"colorStyle\":");
    push_json_str_array(&mut out, COLOR_STYLES);
    out.push_str(",\"appearanceMode\":");
    push_json_str_array(&mut out, APPEARANCE_MODES);
    out.push_str(",\"iconPack\":");
    push_json_str_array(&mut out, ICON_PACKS);
    out.push_str(",\"surfaceMaterial\":");
    push_json_str_array(&mut out, SURFACE_MATERIALS);
    out.push_str("},\"FIELDS_BY_SET\":{");
    for (idx, (set_name, fields)) in FIELD_SETS.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        push_json_str(&mut out, set_name);
        out.push(':');
        push_json_str_array(&mut out, fields);
    }
    out.push_str("}}");
    out
}

static PROTOCOL_CONFIG_JSON: LazyLock<String> = LazyLock::new(build_protocol_config_json);

pub fn protocol_config_json() -> &'static str {
    &PROTOCOL_CONFIG_JSON
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn constants_satisfy_protocol_invariants() {
        assert_eq!(MAX_NOISE_BYTES, 65_535);
        assert_eq!(MAX_NOISE_PLAINTEXT_BYTES, MAX_NOISE_BYTES - 16);
        assert_eq!(MAX_NOISE_BASE64URL_BYTES, 87_380);
        assert_eq!(MAX_IPC_BYTES, 96 * 1024);
        assert_eq!(MAX_CAPTURE_BYTES, 2 * 1024 * 1024);
        assert_eq!(CHUNK_BYTES, 32_768);
        assert_eq!(MAX_CHUNKS, 64);
        assert_eq!(MAX_CHUNKS as usize * CHUNK_BYTES, MAX_CAPTURE_BYTES);
        assert_eq!(MAX_URL_BYTES, 2048);
        assert_eq!(MAX_EDGE_PX, 2048);
        assert_eq!(CAPABILITY_MASK, 63);
        assert_eq!(CAPABILITY_MASK & 31, 31);
        assert_eq!(CAPABILITY_MASK & 15, 15);
        assert_eq!(CONNECT_TIMEOUT_MS, 15_000);
        assert_eq!(ENROLLMENT_TIMEOUT_MS, 90_000);
        assert_eq!(REQUEST_LIFETIME_MS, 60_000);
        assert_eq!(UPLOAD_TIMEOUT_MS, 15_000);
        assert_eq!(TOTP_MIN_DIGITS, 6);
        assert_eq!(TOTP_MAX_DIGITS, 8);
        assert_eq!(MAX_PENDING_REQUESTS, 64);
        assert!(protocol_config_json().len() <= MAX_NOISE_BYTES);
    }

    #[test]
    fn totp_and_page_url_validators_enforce_bounds_and_syntax() {
        for valid in ["000000", "123456", "1234567", "94287082"] {
            assert!(is_valid_totp_code(valid), "{valid} should be valid");
        }
        for invalid in ["", "12345", "123456789", "12345a", " 123456", "١٢٣٤٥٦"] {
            assert!(!is_valid_totp_code(invalid), "{invalid} should be invalid");
        }

        for valid in [
            "http://localhost:8080/login",
            "https://example.test/auth?next=1#top",
            "https://[::1]:443/path",
        ] {
            assert!(is_valid_page_url(valid), "{valid} should be valid");
        }
        let too_long = format!("https://example.test/{}", "a".repeat(MAX_URL_BYTES));
        let multi_byte_too_long = format!("https://example.test/{}", "é".repeat(1024));
        for invalid in [
            "",
            "file:///synthetic.png",
            "ftp://example.test/",
            "https:///missing-host",
            "https://user@example.test/",
            "https://ex ample.test/",
            "https://example.test/\nlogin",
            "https://example.test/\u{0085}login",
            "https://example.test:0/",
            "https://example.test:70000/",
            too_long.as_str(),
            multi_byte_too_long.as_str(),
        ] {
            assert!(!is_valid_page_url(invalid), "{invalid} should be invalid");
        }
    }

    #[test]
    fn description_and_field_role_helpers_match_forms_policy() {
        for login in [
            "Sign in",
            "SIGN-IN",
            "log_in",
            "/login",
            "账号登录",
            "立即登入",
        ] {
            assert!(is_login_description(login));
            assert!(!is_non_login_description(login));
        }
        for non_login in [
            "Sign up",
            "Create an account",
            "Create account",
            "Create a account",
            "Change password",
            "Reset your password",
            "Forgot-your_password",
            "Recover password",
            "Update your password",
            "Subscribe to updates",
            "/login Subscribe to updates",
            "Register",
            "Checkout",
            "Shipping",
            "Contact us",
            "订阅",
            "订购",
            "注册",
            "註冊",
            "创建账号",
            "修改密码",
            "重置密码",
            "更改密碼",
            "忘记密码",
        ] {
            assert!(is_non_login_description(non_login), "{non_login}");
        }

        for name in [
            "user",
            "username",
            "userName",
            "user_name",
            "TANGRAM__PSP_11__userName",
            "login",
            "email",
            "USERNAME",
            "Email",
            "account",
            "phone",
            "手机号/用户名/邮箱",
        ] {
            assert!(is_login_field_name(name), "{name}");
        }
        for name in [
            "",
            "email1",
            "cc-number",
            "firstName",
            "search_user",
            "短信验证码",
        ] {
            assert!(!is_login_field_name(name), "{name}");
        }

        assert_eq!(
            classify_field_role("text", "section-a webauthn username", "", ""),
            Some(FormFieldRole::Username)
        );
        assert_eq!(
            classify_field_role("password", "current-password", "", ""),
            Some(FormFieldRole::Password)
        );
        assert_eq!(
            classify_field_role("password", "", "", ""),
            Some(FormFieldRole::Password)
        );
        assert_eq!(
            classify_field_role("password", "off", "", ""),
            Some(FormFieldRole::Password)
        );
        assert_eq!(
            classify_field_role("password", "new-password", "", ""),
            None
        );
        assert_eq!(
            classify_field_role("password", "new-password", "", "Sign in"),
            Some(FormFieldRole::Password)
        );
        assert_eq!(
            classify_field_role("password", "one-time-code", "", ""),
            Some(FormFieldRole::Totp)
        );
        assert_eq!(
            classify_field_role("number", "one-time-code", "", ""),
            Some(FormFieldRole::Totp)
        );
        assert_eq!(
            classify_field_role("number", "", "otp", "Sign in"),
            Some(FormFieldRole::Totp)
        );
        assert_eq!(
            classify_field_role("email", "", "", "Log in"),
            Some(FormFieldRole::Username)
        );
        assert_eq!(
            classify_field_role("text", "false", "TANGRAM__PSP_11__userName", "登录"),
            Some(FormFieldRole::Username)
        );
        assert_eq!(
            classify_field_role("text", "", "login", "Sign in"),
            Some(FormFieldRole::Username)
        );
        assert_eq!(
            classify_field_role("password", "", "", "Sign in"),
            Some(FormFieldRole::Password)
        );
        assert_eq!(
            classify_field_role("text", "cc-number", "login", "/login"),
            None
        );
        assert_eq!(
            classify_field_role("text", "given-name", "username", "Sign in"),
            None
        );
        assert_eq!(
            classify_field_role("password", "current-password", "", "Change password"),
            None
        );
        assert_eq!(
            classify_field_role("email", "email", "", "/login Subscribe to updates"),
            None
        );
        assert_eq!(
            classify_field_role("text", "current-password", "", "Sign in"),
            None
        );
        assert_eq!(
            classify_field_role("text", "section-验证码 username", "", "Sign in"),
            Some(FormFieldRole::Username)
        );
    }
}
