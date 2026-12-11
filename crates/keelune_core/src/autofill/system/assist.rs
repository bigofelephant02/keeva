use super::allowlist::{is_own_android_package, sanitize_package_name};
use super::{SystemAssistNode, SystemFillFieldSet, SystemParsedAssistForm};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum AssistNodeKind {
    Username,
    Password,
    Otp,
}

fn classify_assist_node(node: &SystemAssistNode) -> Option<AssistNodeKind> {
    let hint = &node.field_hint;
    if !hint.focusable_input || hint.is_multiline {
        return None;
    }
    if node
        .html_tag
        .as_deref()
        .is_some_and(|tag| tag.trim().eq_ignore_ascii_case("textarea"))
    {
        return None;
    }

    let html_input_type = hint
        .html_input_type
        .as_deref()
        .map(|s| s.trim().to_ascii_lowercase());
    if html_input_type.as_deref() == Some("hidden") {
        return None;
    }

    let hints: Vec<String> = hint
        .autofill_hints
        .iter()
        .map(|h| h.trim().to_ascii_lowercase())
        .collect();
    let autocomplete = node
        .html_autocomplete
        .as_deref()
        .map(|s| s.trim().to_ascii_lowercase())
        .unwrap_or_default();
    let autocomplete_tokens: Vec<&str> = autocomplete.split_whitespace().collect();

    if hints
        .iter()
        .any(|h| matches!(h.as_str(), "smsotpcode" | "2faappotpcode" | "one-time-code"))
        || autocomplete_tokens.contains(&"one-time-code")
    {
        return Some(AssistNodeKind::Otp);
    }

    if hints
        .iter()
        .any(|h| matches!(h.as_str(), "password" | "current-password"))
        || autocomplete_tokens.contains(&"current-password")
        || html_input_type.as_deref() == Some("password")
        || hint.is_password
    {
        return Some(AssistNodeKind::Password);
    }

    if hints
        .iter()
        .any(|h| matches!(h.as_str(), "username" | "emailaddress" | "email"))
        || autocomplete_tokens
            .iter()
            .any(|t| matches!(*t, "username" | "email"))
        || html_input_type.as_deref() == Some("email")
        || hint.is_email
    {
        return Some(AssistNodeKind::Username);
    }

    None
}

fn select_assist_slot(slot: &mut Option<(usize, bool)>, index: usize, is_focused: bool) {
    if slot.is_none_or(|(_, prev_focused)| is_focused && !prev_focused) {
        *slot = Some((index, is_focused));
    }
}

/// Classify platform-neutral assist node snapshots in Rust:
/// enforces self-exclusion (`OWN_ANDROID_PACKAGE`), hint/HTML/flag precedence,
/// focus precedence per field kind, and field-set precedence.
pub fn classify_assist_form(
    package_name: &str,
    nodes: &[SystemAssistNode],
) -> Option<SystemParsedAssistForm> {
    if is_own_android_package(Some(package_name)) {
        return None;
    }
    let app_id = sanitize_package_name(Some(package_name))?;
    let mut web_domain: Option<String> = None;
    let mut web_scheme: Option<String> = None;
    let mut username: Option<(usize, bool)> = None;
    let mut password: Option<(usize, bool)> = None;
    let mut otp: Option<(usize, bool)> = None;

    for (index, node) in nodes.iter().enumerate() {
        if web_domain.is_none() {
            web_domain = node
                .web_domain
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_owned);
        }
        if web_scheme.is_none() {
            web_scheme = node
                .web_scheme
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_owned);
        }
        match classify_assist_node(node) {
            Some(AssistNodeKind::Otp) => select_assist_slot(&mut otp, index, node.is_focused),
            Some(AssistNodeKind::Password) => {
                select_assist_slot(&mut password, index, node.is_focused)
            }
            Some(AssistNodeKind::Username) => {
                select_assist_slot(&mut username, index, node.is_focused)
            }
            None => {}
        }
    }

    let username_node = username.map(|(i, _)| i);
    let password_node = password.map(|(i, _)| i);
    let otp_node = otp.map(|(i, _)| i);
    let field_set = match (username_node, password_node, otp_node) {
        (Some(_), Some(_), _) => SystemFillFieldSet::UsernamePassword,
        (None, Some(_), _) => SystemFillFieldSet::Password,
        (_, None, Some(_)) => SystemFillFieldSet::Totp,
        (Some(_), None, None) => SystemFillFieldSet::Username,
        (None, None, None) => return None,
    };

    Some(SystemParsedAssistForm {
        app_id,
        web_domain,
        web_scheme,
        username_node,
        password_node,
        otp_node,
        field_set,
    })
}
