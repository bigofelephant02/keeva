use super::super::super::{Core, Reply, State};
use super::super::{FileVersion, Operation, Pending};

pub(super) struct RecentIdentityPlan {
    pub(super) vault: crate::recent::RecentVault,
    pub(super) retired: Option<String>,
}

pub(super) struct RecentIdentityOutcome {
    pub(super) vault: crate::recent::RecentVault,
    pub(super) retired: Option<String>,
    pub(super) recent_saved: bool,
    pub(super) drop_refs: Vec<String>,
}

impl Core {
    pub(super) fn plan_published_identity_write(
        &self,
        state: &State,
        save: &Pending,
        published: &FileVersion,
    ) -> Option<RecentIdentityPlan> {
        let recent = self.recent()?;
        let active_target = state
            .access
            .target
            .as_ref()
            .filter(|v| v.id == save.library);
        let mut vault = active_target.cloned().or_else(|| {
            recent
                .all_entries()
                .into_iter()
                .find(|v| v.id == save.library)
        })?;
        vault.identity = Some(published.identity.clone());
        vault.remote_version = published.remote_version.clone();
        if vault.source.connection_id().is_some() {
            vault.read_only = published.remote_version.is_none();
            vault.unavailable_reason = None;
        }
        if vault.quick_unlock.is_none() {
            vault.quick_unlock = recent.registration(&vault.id);
        }
        let retired = save.operation.update_recent(&mut vault);
        Some(RecentIdentityPlan { vault, retired })
    }

    pub(super) fn write_published_identity_to_recent(
        &self,
        plan: &RecentIdentityPlan,
    ) -> RecentIdentityOutcome {
        #[cfg(test)]
        if self.recent().is_some() {
            super::super::super::notify_disk_persist(
                super::super::super::DiskPersistHookPoint::RecentStoreEntry,
                self,
            );
        }
        let (recent_saved, drop_refs) = match self
            .recent()
            .and_then(|r| r.store_entry(plan.vault.clone(), false).ok())
        {
            Some(released) => (true, released),
            None => (false, Vec::new()),
        };
        RecentIdentityOutcome {
            vault: plan.vault.clone(),
            retired: plan.retired.clone(),
            recent_saved,
            drop_refs,
        }
    }

    pub(super) fn commit_published_identity(
        &self,
        state: &mut State,
        save: &Pending,
        epoch_stable: bool,
        outcome: Option<RecentIdentityOutcome>,
        reply: &mut Reply,
    ) -> bool {
        let Some(outcome) = outcome else {
            return self.recent().is_some();
        };
        let mut drop_refs = outcome.drop_refs;
        if epoch_stable {
            let vault = outcome.vault;
            if let Some(target) = state.access.target.as_mut().filter(|t| t.id == vault.id) {
                target.identity = vault.identity;
                target.remote_version = vault.remote_version;
                target.read_only = vault.read_only;
                target.unavailable_reason = vault.unavailable_reason;
                target.display_name = vault.display_name;
                target.key_file = vault.key_file.clone();
                target.quick_unlock = vault.quick_unlock;
            }
            if state
                .access
                .target
                .as_ref()
                .is_some_and(|t| t.id == vault.id)
                && matches!(save.operation, Operation::Credentials(_))
                && let Some(old_key) = state.access.accept_saved_key_file(vault.key_file)
            {
                drop_refs.push(old_key);
            }
            if let Some(old_key) = outcome.retired {
                drop_refs.push(old_key);
            }
        }
        self.release_access_refs(state, drop_refs, reply);
        outcome.recent_saved
    }
}
