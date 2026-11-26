//! Product form rules shared across UI implementations.
use crate::CoreError;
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
pub const MAX_ENTRY_TAGS: usize = 64;
pub const MAX_TAG_BYTES: usize = 128;
const MAX_TAG_PAYLOAD: usize = 2048;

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

pub fn validate_new_password(bytes: usize) -> Result<(), CoreError> {
    let bytes = u32::try_from(bytes).map_err(|_| CoreError::ResourceLimit)?;
    match password(bytes, true) {
        Check::Valid => Ok(()),
        Check::TooLong => Err(CoreError::ResourceLimit),
        _ => Err(CoreError::InvalidArgument),
    }
}

pub fn validate_vault_creation_input(name: &str, password_bytes: usize) -> Result<(), CoreError> {
    if vault_name(name) != Check::Valid {
        return Err(CoreError::InvalidArgument);
    }
    validate_new_password(password_bytes)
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

/// Values representable by the KDBX history metadata model.
pub fn validate_history_limit(value: i64) -> Result<(), CoreError> {
    if value < -1 || isize::try_from(value).is_err() {
        return Err(CoreError::InvalidArgument);
    }
    Ok(())
}

pub const MAX_ATTACHMENT_NAME_BYTES: usize = 255;

pub fn validate_attachment_name(name: &str) -> Result<(), CoreError> {
    if name.is_empty()
        || name.len() > MAX_ATTACHMENT_NAME_BYTES
        || matches!(name, "." | "..")
        || name.contains(['/', '\\'])
        || name.chars().any(char::is_control)
    {
        return Err(CoreError::InvalidArgument);
    }
    Ok(())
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
    } else if name.len() > MAX_TAG_BYTES {
        Check::TooLong
    } else if name.contains(';') || name.chars().any(char::is_control) {
        Check::Invalid
    } else {
        Check::Valid
    }
}

/// Count the original raw tags without rewriting legacy metadata.
pub fn tag_payload<'a>(tags: impl IntoIterator<Item = &'a str>) -> Result<usize, CoreError> {
    let mut bytes = 0usize;
    for (index, tag) in tags.into_iter().enumerate() {
        if index >= MAX_ENTRY_TAGS {
            return Err(CoreError::ResourceLimit);
        }
        bytes = bytes
            .checked_add(tag.len() + 1)
            .filter(|total| *total <= MAX_TAG_PAYLOAD)
            .ok_or(CoreError::ResourceLimit)?;
    }
    Ok(bytes)
}

pub fn checked_tags(tags: &[String]) -> Result<usize, CoreError> {
    let bytes = tag_payload(tags.iter().map(String::as_str))?;
    let mut seen = std::collections::BTreeSet::new();
    if tags
        .iter()
        .any(|name| tag(name) != Check::Valid || !seen.insert(name.as_str()))
    {
        return Err(CoreError::InvalidArgument);
    }
    Ok(bytes)
}

/// Preserve stored order and budget only the tags visible to clients.
pub fn project_entry_tags(stored: &[String]) -> Result<Vec<String>, CoreError> {
    let mut seen = std::collections::HashSet::new();
    let mut tags = Vec::new();
    for tag in stored {
        // Legacy delimiters can produce empty segments. They have no tag identity.
        if tag.is_empty() {
            continue;
        }
        if tag.len() > MAX_TAG_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        if seen.insert(tag.as_str()) {
            if tags.len() == MAX_ENTRY_TAGS {
                return Err(CoreError::ResourceLimit);
            }
            tags.push(tag.as_str());
        }
    }
    tag_payload(tags.iter().copied())?;
    Ok(tags.into_iter().map(str::to_owned).collect())
}

pub fn validate_tag_edit_payload(tags: &[String]) -> Result<(), CoreError> {
    if tags.is_empty() || tags.len() > MAX_ENTRY_TAGS {
        return Err(CoreError::InvalidArgument);
    }
    checked_tags(tags).map(|_| ())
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
    if tag_payload(
        selected
            .iter()
            .map(String::as_str)
            .chain(std::iter::once(name.as_str())),
    )
    .is_err()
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
    fn attachment_names_use_the_utf8_bound_and_reject_path_components() {
        let at_limit = "合".repeat(MAX_ATTACHMENT_NAME_BYTES / "合".len());
        assert_eq!(at_limit.len(), MAX_ATTACHMENT_NAME_BYTES);
        assert!(validate_attachment_name(&at_limit).is_ok());
        assert!(validate_attachment_name(&(at_limit + "a")).is_err());
        for invalid in ["", ".", "..", "sub/file", "sub\\file", "line\n"] {
            assert!(validate_attachment_name(invalid).is_err());
        }
    }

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
