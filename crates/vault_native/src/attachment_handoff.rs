use crate::api::BridgeStagedAttachment;
use std::collections::BTreeSet;

pub(crate) enum Admission {
    Accepted,
    Duplicate,
    Rejected,
}

#[derive(Default)]
pub(crate) struct Owner {
    tokens: BTreeSet<String>,
    closed: bool,
}

impl Owner {
    pub(crate) fn admit(&mut self, item: &BridgeStagedAttachment, live: bool) -> Admission {
        let Some(token) = item.token.as_ref().filter(|token| !token.is_empty()) else {
            return Admission::Rejected;
        };
        if self.tokens.contains(token) {
            return Admission::Duplicate;
        }
        if self.closed || !live || item.name.is_none() || item.bytes.is_none() {
            return Admission::Rejected;
        }
        self.tokens.insert(token.clone());
        Admission::Accepted
    }

    pub(crate) fn owns(&self, token: &str) -> bool {
        self.tokens.contains(token)
    }

    pub(crate) fn transfer(&mut self, token: &str) -> bool {
        self.tokens.remove(token)
    }

    pub(crate) fn close(&mut self, consumed: bool) -> Option<Vec<String>> {
        if std::mem::replace(&mut self.closed, true) {
            return None;
        }
        let tokens = std::mem::take(&mut self.tokens);
        Some(if consumed { Vec::new() } else { tokens.into_iter().collect() })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn retirement_rejects_late_results_and_only_releases_unconsumed_tokens() {
        let attachment = |token: &str| BridgeStagedAttachment {
            name: Some("synthetic.bin".into()),
            bytes: Some(0),
            token: Some(token.into()),
        };
        let mut owner = Owner::default();
        assert!(matches!(owner.admit(&attachment("apply"), true), Admission::Accepted));
        assert!(matches!(owner.admit(&attachment("apply"), true), Admission::Duplicate));
        assert!(matches!(owner.admit(&attachment("remove"), true), Admission::Accepted));
        assert!(owner.transfer("apply"));
        assert_eq!(owner.close(false), Some(vec!["remove".into()]));
        assert!(matches!(owner.admit(&attachment("late"), true), Admission::Rejected));
        assert_eq!(owner.close(false), None);
    }
}
