use super::allowlist::{is_own_android_package, sanitize_package_name};
use super::{SystemAssistNode, SystemFillFieldSet, SystemParsedAssistForm};
use crate::autofill::protocol_constants::{
    is_disallowed_autocomplete_token, is_login_field_name, is_negative_username_hint,
    is_otp_field_hint,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum AssistNodeKind {
    Username,
    Password,
    Otp,
}

fn non_text_html_input(html_input_type: Option<&str>) -> bool {
    matches!(
        html_input_type,
        Some(
            "hidden"
                | "checkbox"
                | "radio"
                | "submit"
                | "button"
                | "reset"
                | "file"
                | "image"
                | "range"
                | "color"
                | "date"
                | "datetime-local"
                | "month"
                | "time"
                | "week"
        )
    )
}

fn combined_field_hints(node: &SystemAssistNode) -> String {
    let hint = &node.field_hint;
    let mut parts = Vec::with_capacity(5);
    for raw in [
        hint.html_name.as_deref(),
        hint.html_id.as_deref(),
        hint.html_label.as_deref(),
        hint.view_hint.as_deref(),
        hint.view_id_entry.as_deref(),
    ]
    .into_iter()
    .flatten()
    {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            parts.push(trimmed);
        }
    }
    parts.join(" ")
}

fn classify_ua_autofill_hints(raw: Option<&str>) -> Option<AssistNodeKind> {
    let raw = raw?.trim();
    if raw.is_empty() {
        return None;
    }
    for token in raw.split(|c: char| c.is_whitespace() || matches!(c, ',' | ';')) {
        let upper = token.trim().to_ascii_uppercase();
        if upper.is_empty() {
            continue;
        }
        if matches!(
            upper.as_str(),
            "ONE_TIME_CODE" | "OTP" | "SMS_OTP" | "EMAIL_OTP"
        ) {
            return Some(AssistNodeKind::Otp);
        }
        if matches!(
            upper.as_str(),
            "PASSWORD" | "ACCOUNT_CREATION_PASSWORD" | "CONFIRMATION_PASSWORD" | "NEW_PASSWORD"
        ) {
            return Some(AssistNodeKind::Password);
        }
        if matches!(
            upper.as_str(),
            "USERNAME"
                | "SINGLE_USERNAME"
                | "SINGLE_USERNAME_FORGOT_PASSWORD"
                | "USERNAME_AND_EMAIL_ADDRESS"
                | "EMAIL_ADDRESS"
        ) {
            return Some(AssistNodeKind::Username);
        }
    }
    None
}

fn has_disallowed_autocomplete(tokens: &[&str]) -> bool {
    tokens.iter().any(|token| {
        !token.starts_with("section-")
            && *token != "webauthn"
            && is_disallowed_autocomplete_token(token)
    })
}

fn classify_assist_node(node: &SystemAssistNode) -> Option<AssistNodeKind> {
    let hint = &node.field_hint;
    if !hint.focusable_input || hint.is_multiline || (hint.is_hidden && !node.is_focused) {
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
    if non_text_html_input(html_input_type.as_deref()) {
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
    if has_disallowed_autocomplete(&autocomplete_tokens) {
        return None;
    }

    if hints
        .iter()
        .any(|h| matches!(h.as_str(), "smsotpcode" | "2faappotpcode" | "one-time-code"))
        || autocomplete_tokens.contains(&"one-time-code")
    {
        return Some(AssistNodeKind::Otp);
    }

    if hints.iter().any(|h| {
        matches!(
            h.as_str(),
            "password" | "current-password" | "newpassword" | "new-password"
        )
    }) || autocomplete_tokens
        .iter()
        .any(|t| matches!(*t, "current-password" | "new-password"))
        || html_input_type.as_deref() == Some("password")
        || hint.is_password
    {
        return Some(AssistNodeKind::Password);
    }

    if hints.iter().any(|h| {
        matches!(
            h.as_str(),
            "username" | "newusername" | "emailaddress" | "email"
        )
    }) || autocomplete_tokens
        .iter()
        .any(|t| matches!(*t, "username" | "email"))
        || html_input_type.as_deref() == Some("email")
        || hint.is_email
    {
        return Some(AssistNodeKind::Username);
    }

    if let Some(ua_kind) = classify_ua_autofill_hints(hint.ua_autofill_hints.as_deref()) {
        return Some(ua_kind);
    }

    let text_hints = combined_field_hints(node);
    if !text_hints.is_empty() {
        if is_otp_field_hint(&text_hints) {
            return Some(AssistNodeKind::Otp);
        }
        if !hint.is_numeric && is_login_field_name(&text_hints) {
            return Some(AssistNodeKind::Username);
        }
    }

    None
}

fn is_preceding_username_candidate(node: &SystemAssistNode) -> bool {
    let hint = &node.field_hint;
    if !hint.focusable_input
        || hint.is_multiline
        || hint.is_password
        || hint.is_numeric
        || (hint.is_hidden && !node.is_focused)
    {
        return false;
    }
    if node
        .html_tag
        .as_deref()
        .is_some_and(|tag| tag.trim().eq_ignore_ascii_case("textarea"))
    {
        return false;
    }
    let html_input_type = hint
        .html_input_type
        .as_deref()
        .map(|s| s.trim().to_ascii_lowercase());
    if non_text_html_input(html_input_type.as_deref())
        || matches!(
            html_input_type.as_deref(),
            Some("password" | "search" | "number")
        )
    {
        return false;
    }
    let autocomplete = node
        .html_autocomplete
        .as_deref()
        .map(|s| s.trim().to_ascii_lowercase())
        .unwrap_or_default();
    let autocomplete_tokens: Vec<&str> = autocomplete.split_whitespace().collect();
    if has_disallowed_autocomplete(&autocomplete_tokens)
        || autocomplete_tokens.contains(&"one-time-code")
    {
        return false;
    }
    let text_hints = combined_field_hints(node);
    !is_negative_username_hint(&text_hints) && !is_otp_field_hint(&text_hints)
}

fn select_assist_slot(slot: &mut Option<(usize, bool)>, index: usize, is_focused: bool) {
    if slot.is_none_or(|(_, prev_focused)| is_focused && !prev_focused) {
        *slot = Some((index, is_focused));
    }
}

fn trimmed_non_empty(value: Option<&str>) -> Option<String> {
    value
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
}

fn resolve_origin_for_selection(
    nodes: &[SystemAssistNode],
    focused_indices: &[usize],
) -> (Option<String>, Option<String>) {
    let mut fallback_domain: Option<String> = None;
    let mut fallback_scheme: Option<String> = None;
    for node in nodes {
        if fallback_domain.is_none() {
            fallback_domain = trimmed_non_empty(node.web_domain.as_deref());
        }
        if fallback_scheme.is_none() {
            fallback_scheme = trimmed_non_empty(node.web_scheme.as_deref());
        }
    }
    for &idx in focused_indices {
        if let Some(node) = nodes.get(idx) {
            let domain = trimmed_non_empty(node.web_domain.as_deref());
            if domain.is_some() {
                let scheme = trimmed_non_empty(node.web_scheme.as_deref()).or(fallback_scheme);
                return (domain, scheme);
            }
        }
    }
    (fallback_domain, fallback_scheme)
}

/// Classify platform-neutral assist node snapshots in Rust:
/// enforces self-exclusion (`OWN_ANDROID_PACKAGE`), hint/HTML/flag/UA precedence,
/// password-anchor username fallback, focus precedence per field kind, and field-set precedence.
pub fn classify_assist_form(
    package_name: &str,
    nodes: &[SystemAssistNode],
) -> Option<SystemParsedAssistForm> {
    if is_own_android_package(Some(package_name)) {
        return None;
    }
    let app_id = sanitize_package_name(Some(package_name))?;
    let mut username: Option<(usize, bool)> = None;
    let mut password: Option<(usize, bool)> = None;
    let mut otp: Option<(usize, bool)> = None;

    for (index, node) in nodes.iter().enumerate() {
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

    if username.is_none()
        && let Some((pass_idx, _)) = password
        && let Some(inferred_idx) = (0..pass_idx)
            .rev()
            .find(|&idx| is_preceding_username_candidate(&nodes[idx]))
    {
        username = Some((inferred_idx, nodes[inferred_idx].is_focused));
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

    let mut focused_origin_nodes = Vec::with_capacity(3);
    for (idx, focused) in [password, username, otp].into_iter().flatten() {
        if focused && !focused_origin_nodes.contains(&idx) {
            focused_origin_nodes.push(idx);
        }
    }
    let (web_domain, web_scheme) = resolve_origin_for_selection(nodes, &focused_origin_nodes);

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
