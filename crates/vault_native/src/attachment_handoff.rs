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
    retired: bool,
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
        if self.retired || !live || item.name.is_none() || item.bytes.is_none() {
            return Admission::Rejected;
        }
        self.tokens.insert(token.clone());
        Admission::Accepted
    }

    pub(crate) fn owns(&self, token: &str) -> bool {
        !self.retired && self.tokens.contains(token)
    }

    pub(crate) fn transfer(&mut self, token: &str) -> bool {
        self.tokens.remove(token)
    }

    pub(crate) fn begin_close(&mut self, consumed: bool) -> Option<Vec<String>> {
        self.retired = true;
        if consumed {
            self.tokens.clear();
        }
        (!self.closed).then(|| self.tokens.iter().cloned().collect())
    }

    pub(crate) fn confirm_discard(&mut self) {
        self.tokens.clear();
    }

    pub(crate) fn confirm_close(&mut self) {
        self.closed = true;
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
        assert_eq!(owner.begin_close(false), Some(vec!["remove".into()]));
        assert!(matches!(owner.admit(&attachment("late"), true), Admission::Rejected));
        assert_eq!(owner.begin_close(false), Some(vec!["remove".into()]));
        owner.confirm_discard();
        assert_eq!(owner.begin_close(false), Some(Vec::new()));
        owner.confirm_close();
        assert_eq!(owner.begin_close(false), None);
    }
}
