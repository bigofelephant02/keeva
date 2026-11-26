//! Exact record proofs shared by the filesystem enrollment adapters.
use vault_application::quick_unlock::{
    EnrollmentConfigurationPhase, EnrollmentConfigurationRecord, EnrollmentIntent,
    EnrollmentJournalPhase, EnrollmentJournalRecord,
};
use vault_domain::CoreError;

/// The caller holds the metadata lock and supplies the verified current row.
pub fn journal_transition(
    previous: Option<EnrollmentJournalRecord>,
    next: EnrollmentJournalRecord,
) -> Result<(), CoreError> {
    use EnrollmentJournalPhase as Phase;
    if previous.is_some_and(|old| {
        old.intent() != next.intent()
            || (old.phase() == Phase::Retired && next.phase() != Phase::Retired)
            || (old.phase() == Phase::Committed && next.phase() == Phase::Intent)
    }) || (previous.is_none() && next.phase() == Phase::Committed)
    {
        return Err(CoreError::Conflict);
    }
    Ok(())
}

/// Proves cleanup cannot delete the credential selected by the durable row.
pub fn non_active_enrollment(
    current: EnrollmentConfigurationRecord,
    intent: EnrollmentIntent,
) -> Result<(), CoreError> {
    use EnrollmentConfigurationPhase as Phase;
    if current.source() != intent.source() {
        return Err(CoreError::Conflict);
    }
    let permitted = match current.phase() {
        Phase::Enabled => {
            current.record() != Some(intent.record())
                || current.ownership() != Some(intent.ownership())
                || current.credential_version() != intent.credential_version()
        }
        Phase::Disabled => current.credential_version() > intent.credential_version(),
        Phase::RevocationPending => {
            current
                .credential_version()
                .max(current.pending_version().unwrap_or(0))
                > intent.credential_version()
        }
    };
    if permitted {
        Ok(())
    } else {
        Err(CoreError::Conflict)
    }
}
