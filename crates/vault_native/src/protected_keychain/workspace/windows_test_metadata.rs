//! Synthetic ports used only to exercise the common Quick Unlock handoff.
use super::{DirectoryIdentity, attach_ports};
use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex},
};
use vault_application::{
    CoreHost, SessionToken, allocate_handle,
    quick_unlock::{
        EnrollmentConfigurationPhase, EnrollmentConfigurationPublication,
        EnrollmentConfigurationRecord, EnrollmentConfigurationStore, EnrollmentIntent,
        EnrollmentJournal, EnrollmentJournalPhase, EnrollmentJournalPublication,
        EnrollmentJournalRecord, EnrollmentRetirementPublication, EnrollmentSourceIdentity,
        QuickUnlockConfigurationPublication,
    },
};
use vault_domain::CoreError;

type Config = EnrollmentConfigurationRecord;
type Record = EnrollmentJournalRecord;

#[derive(Default)]
struct TestJournal(Mutex<BTreeMap<[u8; 32], Record>>);

impl EnrollmentJournal for TestJournal {
    fn persist(
        &self,
        row: Record,
        publication: &EnrollmentJournalPublication<'_>,
    ) -> Result<(), CoreError> {
        let id = row.intent().record().identifier();
        let mut rows = self.0.lock().map_err(|_| CoreError::Internal)?;
        publication.publish(|| {
            if row.phase() == EnrollmentJournalPhase::Retired {
                rows.remove(&id);
            } else {
                rows.insert(id, row);
            }
            Ok(())
        })
    }

    fn load(&self) -> Result<Vec<Record>, CoreError> {
        Ok(self
            .0
            .lock()
            .map_err(|_| CoreError::Internal)?
            .values()
            .copied()
            .collect())
    }
}

#[derive(Default)]
struct TestConfiguration(Mutex<BTreeMap<[u8; 32], Config>>);

impl EnrollmentConfigurationStore for TestConfiguration {
    fn with_non_active_enrollment(
        &self,
        intent: EnrollmentIntent,
        publication: &EnrollmentRetirementPublication<'_>,
    ) -> Result<(), CoreError> {
        let rows = self.0.lock().map_err(|_| CoreError::Internal)?;
        let current = rows
            .get(&intent.source().bytes())
            .ok_or(CoreError::NotFound)?;
        // These fixtures only retire explicitly disabled credentials. Keep the
        // other retirement states in the platform persistence acceptance tests.
        if current.phase() != EnrollmentConfigurationPhase::Disabled
            || current.credential_version() <= intent.credential_version()
        {
            return Err(CoreError::Conflict);
        }
        publication.retire()
    }

    fn with_exact_current(
        &self,
        expected: Config,
        publication: &QuickUnlockConfigurationPublication<'_>,
    ) -> Result<SessionToken, CoreError> {
        let rows = self.0.lock().map_err(|_| CoreError::Internal)?;
        if rows.get(&expected.source().bytes()) != Some(&expected) {
            return Err(CoreError::Conflict);
        }
        publication.publish()
    }

    fn load(&self) -> Result<Vec<Config>, CoreError> {
        Ok(self
            .0
            .lock()
            .map_err(|_| CoreError::Internal)?
            .values()
            .copied()
            .collect())
    }

    fn persist(
        &self,
        expected: Option<Config>,
        next: Config,
        publication: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError> {
        let mut rows = self.0.lock().map_err(|_| CoreError::Internal)?;
        let id = next.source().bytes();
        if rows.get(&id).copied() != expected {
            return Err(CoreError::Conflict);
        }
        publication.publish(|| {
            rows.insert(id, next);
            Ok(())
        })
    }
}

pub(crate) fn attach(
    owner: u64,
    source: u64,
    host: Arc<CoreHost>,
    stable: [u8; 32],
) -> Result<(), CoreError> {
    let identity = || {
        Ok::<_, CoreError>(DirectoryIdentity::new(
            0,
            u128::from(allocate_handle()?).to_le_bytes(),
        ))
    };
    attach_ports(
        owner,
        source,
        host,
        EnrollmentSourceIdentity::new(stable)?,
        (identity()?, Arc::new(TestJournal::default())),
        (identity()?, Arc::new(TestConfiguration::default())),
    )
}
