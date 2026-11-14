//! Shared group-edit rules, independent of UI and file format adapters.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NameCheck {
    Valid,
    Required,
    TooLong,
    Invalid,
}

pub fn check_name(name: &str) -> NameCheck {
    if name.trim().is_empty() {
        NameCheck::Required
    } else if name.len() > 4096 {
        NameCheck::TooLong
    } else if name.contains('\0') {
        NameCheck::Invalid
    } else {
        NameCheck::Valid
    }
}

pub fn parse_tags(input: &str) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    input
        .split([',', '，'])
        .map(str::trim)
        .filter(|tag| !tag.is_empty() && seen.insert((*tag).to_owned()))
        .map(str::to_owned)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn group_form_and_mutation_share_utf8_limit_and_stable_tag_normalization() {
        assert_eq!(check_name("  "), NameCheck::Required);
        assert_eq!(check_name(&"库".repeat(1366)), NameCheck::TooLong);
        assert_eq!(check_name("a\0b"), NameCheck::Invalid);
        assert_eq!(check_name("工作"), NameCheck::Valid);
        assert_eq!(parse_tags(" 工作，个人, 工作 , ,个人 "), ["工作", "个人"]);
    }
}
