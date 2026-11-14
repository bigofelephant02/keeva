//! Product form rules shared across UI implementations.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Check {
    Valid,
    Required,
    TooLong,
    Invalid,
    Duplicate,
    Reserved,
    Limit,
    Mismatch,
}

pub const MAX_PASSWORD_BYTES: usize = 4096;

pub fn password(bytes: u32, confirmation_matches: bool) -> Check {
    if bytes == 0 {
        Check::Required
    } else if bytes as usize > MAX_PASSWORD_BYTES {
        Check::TooLong
    } else if !confirmation_matches {
        Check::Mismatch
    } else {
        Check::Valid
    }
}

pub fn vault_name(name: &str) -> Check {
    if name.trim().is_empty() {
        Check::Required
    } else if name.len() > 4096 {
        Check::TooLong
    } else if name.chars().any(char::is_control) {
        Check::Invalid
    } else {
        Check::Valid
    }
}

pub fn custom_field(name: &str, existing: &[String]) -> Check {
    if name.is_empty() {
        Check::Required
    } else if name.len() > 4096 {
        Check::TooLong
    } else if name.chars().any(char::is_control) {
        Check::Invalid
    } else if existing.iter().any(|old| old == name) {
        Check::Duplicate
    } else if matches!(
        name,
        "Title"
            | "UserName"
            | "Password"
            | "URL"
            | "Notes"
            | "otp"
            | "Keeplune.Icon"
            | "Keeplune.Type"
    ) {
        Check::Reserved
    } else {
        Check::Valid
    }
}

pub fn tag(name: &str) -> Check {
    if name.is_empty() {
        Check::Required
    } else if name.len() > 128 {
        Check::TooLong
    } else if name.contains(';') || name.chars().any(char::is_control) {
        Check::Invalid
    } else {
        Check::Valid
    }
}

pub fn select_tag(mut selected: Vec<String>, name: String, choose: bool) -> (Vec<String>, Check) {
    if !choose {
        selected.retain(|tag| tag != &name);
        return (selected, Check::Valid);
    }
    let checked = tag(&name);
    if checked != Check::Valid {
        return (selected, checked);
    }
    if selected.contains(&name) {
        return (selected, Check::Valid);
    }
    if selected.len() >= 64
        || selected.iter().map(|tag| tag.len() + 1).sum::<usize>() + name.len() + 1 > 2048
    {
        return (selected, Check::Limit);
    }
    selected.push(name);
    (selected, Check::Valid)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn form_rules_cover_utf8_reserved_names_and_aggregate_tag_limit() {
        assert_eq!(password(4097, true), Check::TooLong);
        assert_eq!(password(6, false), Check::Mismatch);
        assert_eq!(vault_name("\0"), Check::Invalid);
        assert_eq!(custom_field("Keeplune.Type", &[]), Check::Reserved);
        let tags: Vec<_> = (0..16)
            .map(|n| format!("{n:03}{}", "a".repeat(125)))
            .collect();
        let (unchanged, check) = select_tag(tags.clone(), "new".into(), true);
        assert_eq!(check, Check::Limit);
        assert_eq!(unchanged, tags);
        let (selected, check) = select_tag(vec!["工作".into()], "工作".into(), true);
        assert_eq!(check, Check::Valid);
        assert_eq!(selected.len(), 1);
    }
}
