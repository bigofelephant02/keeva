//! Store the reserved slot before a platform can create the staged file.
use std::{
    fs::{self, File},
    io::{self, Read},
    path::{Path, PathBuf},
};

use std::fs::TryLockError;

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::{
    DiskFileVersion, Error, FileVersion, MAX_ID_BYTES, MAX_RECORD_BYTES, MAX_REFERENCE_BYTES,
    Record, Store, bounded, ensure_directory, open_directory, private_options, read_record,
    sync_edit,
};

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(in crate::session) struct StagingReservation {
    pub library: String,
    pub operation_id: String,
    #[serde(with = "DiskFileVersion")]
    pub original: FileVersion,
    pub candidate_digest: [u8; 32],
    pub location_reference: String,
    pub slot_reference: String,
    #[serde(default)]
    pub changes_credentials: bool,
    #[serde(default)]
    pub discarding: bool,
}

#[derive(Clone, PartialEq, Eq)]
pub(in crate::session) enum Evidence {
    Reserved(StagingReservation),
    Prepared(Record),
}

impl Evidence {
    pub(in crate::session) fn original(&self) -> &FileVersion {
        match self {
            Self::Reserved(value) => &value.original,
            Self::Prepared(value) => &value.original,
        }
    }

    pub(in crate::session) fn location_reference(&self) -> &str {
        match self {
            Self::Reserved(value) => &value.location_reference,
            Self::Prepared(value) => &value.location_reference,
        }
    }
}

impl StagingReservation {
    fn validate(&self) -> Result<(), Error> {
        for value in [
            &self.library,
            &self.original.identity.scope,
            &self.original.identity.value,
        ] {
            bounded(value, MAX_ID_BYTES)?;
        }
        let operation = Uuid::parse_str(&self.operation_id).map_err(|_| Error::Invalid)?;
        if operation.is_nil() || operation.to_string() != self.operation_id {
            return Err(Error::Invalid);
        }
        for reference in [&self.location_reference, &self.slot_reference] {
            bounded(reference, MAX_REFERENCE_BYTES)?;
        }
        if self.location_reference == self.slot_reference {
            return Err(Error::Invalid);
        }
        Ok(())
    }

    fn matches_prepared(&self, record: &Record) -> bool {
        self.library == record.library
            && self.original == record.original
            && self.location_reference == record.location_reference
            && self.slot_reference == record.staged_reference
            && self.candidate_digest == record.staged.digest
            && self.changes_credentials == record.changes_credentials
            && !self.discarding
    }
}

impl Store {
    pub(in crate::session) fn acquire_execution(&self, library: &str) -> Result<File, Error> {
        let path = self.path(library)?.with_extension("execution.lock");
        if let Ok(metadata) = fs::symlink_metadata(&path)
            && !metadata.is_file()
        {
            return Err(Error::Corrupt);
        }
        ensure_directory(&self.directory)?;
        let lock = private_options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(path)?;
        lock.try_lock().map_err(|error| match error {
            TryLockError::WouldBlock => Error::Busy,
            TryLockError::Error(error) => error.into(),
        })?;
        Ok(lock)
    }

    pub(in crate::session) fn evidence(&self, library: &str) -> Result<Option<Evidence>, Error> {
        let record = self.path(library)?;
        let reservation = self.reservation_path(library)?;
        let Some(_lock) = self.lock()? else {
            return Ok(None);
        };
        let record = read_record(&record, library)?;
        let reservation = read_reservation(&reservation, library)?;
        match (record, reservation) {
            (Some(record), Some(reservation)) if !reservation.matches_prepared(&record) => {
                Err(Error::Conflict)
            }
            (Some(record), _) => Ok(Some(Evidence::Prepared(record))),
            (None, Some(reservation)) => Ok(Some(Evidence::Reserved(reservation))),
            (None, None) => Ok(None),
        }
    }

    pub(in crate::session) fn settle_promotion(&self, record: &Record) -> Result<(), Error> {
        if let Some(reservation) = self.staging_reservation(&record.library)? {
            self.promote_staging(&reservation, record)?;
        }
        Ok(())
    }

    pub(in crate::session) fn mark_discarding(&self, evidence: &mut Evidence) -> Result<(), Error> {
        if let Evidence::Prepared(record) = evidence {
            self.settle_promotion(record)?;
        }
        let _lock = self.lock()?.ok_or(Error::Conflict)?;
        let directory = open_directory(&self.directory)?;
        let (path, bytes) = match evidence {
            Evidence::Reserved(reservation) => {
                let path = self.reservation_path(&reservation.library)?;
                if read_reservation(&path, &reservation.library)?.as_ref() != Some(reservation)
                    || read_record(&self.path(&reservation.library)?, &reservation.library)?
                        .is_some()
                {
                    return Err(Error::Conflict);
                }
                if reservation.discarding {
                    return sync_edit(&directory);
                }
                reservation.discarding = true;
                (path, encode(reservation)?)
            }
            Evidence::Prepared(record) => {
                let path = self.path(&record.library)?;
                if read_record(&path, &record.library)?.as_ref() != Some(record) {
                    return Err(Error::Conflict);
                }
                if record.discarding {
                    return sync_edit(&directory);
                }
                record.discarding = true;
                (path, encode(record)?)
            }
        };
        Self::install(&path, &bytes, &directory)
    }

    pub(in crate::session) fn staging_reservation(
        &self,
        library: &str,
    ) -> Result<Option<StagingReservation>, Error> {
        let path = self.reservation_path(library)?;
        let Some(_lock) = self.lock()? else {
            return Ok(None);
        };
        read_reservation(&path, library)
    }

    pub(in crate::session) fn reserve_staging(
        &self,
        reservation: &StagingReservation,
    ) -> Result<(), Error> {
        reservation.validate()?;
        let path = self.reservation_path(&reservation.library)?;
        let bytes = encode(reservation)?;
        ensure_directory(&self.directory)?;
        let _lock = self.lock()?.ok_or(Error::Io(io::ErrorKind::NotFound))?;
        let directory = open_directory(&self.directory)?;
        if let Some(existing) = read_reservation(&path, &reservation.library)? {
            return if &existing == reservation {
                sync_edit(&directory)
            } else {
                Err(Error::Conflict)
            };
        }
        if read_record(&self.path(&reservation.library)?, &reservation.library)?.is_some() {
            return Err(Error::Conflict);
        }
        Self::install(&path, &bytes, &directory)
    }

    pub(in crate::session) fn promote_staging(
        &self,
        reservation: &StagingReservation,
        record: &Record,
    ) -> Result<(), Error> {
        reservation.validate()?;
        record.validate()?;
        if !reservation.matches_prepared(record) {
            return Err(Error::Conflict);
        }
        let reservation_path = self.reservation_path(&reservation.library)?;
        let record_path = self.path(&record.library)?;
        let _lock = self.lock()?.ok_or(Error::Conflict)?;
        if read_reservation(&reservation_path, &reservation.library)?.as_ref() != Some(reservation)
        {
            return Err(Error::Conflict);
        }

        let directory = open_directory(&self.directory)?;
        match read_record(&record_path, &record.library)? {
            Some(existing) if &existing != record => return Err(Error::Conflict),
            Some(_) => sync_edit(&directory)?,
            None => Self::install(&record_path, &encode(record)?, &directory)?,
        }

        // Leave the reservation until the prepared record is durable.
        fs::remove_file(reservation_path)?;
        sync_edit(&directory)
    }

    /// Clears only a private record. The caller confirms the slot is settled first.
    pub(in crate::session) fn clear_staging(
        &self,
        reservation: &StagingReservation,
    ) -> Result<(), Error> {
        reservation.validate()?;
        let path = self.reservation_path(&reservation.library)?;
        let Some(_lock) = self.lock()? else {
            return Ok(());
        };
        let directory = open_directory(&self.directory)?;
        if let Some(existing) = read_reservation(&path, &reservation.library)? {
            if &existing != reservation {
                return Err(Error::Conflict);
            }
            sync_edit(&directory)?;
            fs::remove_file(path)?;
        }
        sync_edit(&directory)
    }

    fn reservation_path(&self, library: &str) -> Result<PathBuf, Error> {
        Ok(self.path(library)?.with_extension("staging.json"))
    }
}

fn encode(record: &impl Serialize) -> Result<Vec<u8>, Error> {
    let bytes = serde_json::to_vec(record).map_err(|_| Error::Invalid)?;
    if bytes.len() > MAX_RECORD_BYTES {
        return Err(Error::Limit);
    }
    Ok(bytes)
}

fn read_reservation(path: &Path, library: &str) -> Result<Option<StagingReservation>, Error> {
    let metadata = match fs::symlink_metadata(path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    if !metadata.is_file() || metadata.len() > MAX_RECORD_BYTES as u64 {
        return Err(Error::Corrupt);
    }
    let mut bytes = Vec::new();
    File::open(path)?
        .take(MAX_RECORD_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() > MAX_RECORD_BYTES {
        return Err(Error::Corrupt);
    }
    let reservation: StagingReservation =
        serde_json::from_slice(&bytes).map_err(|_| Error::Corrupt)?;
    if reservation.library != library || reservation.validate().is_err() {
        return Err(Error::Corrupt);
    }
    Ok(Some(reservation))
}

#[cfg(test)]
mod tests {
    use super::super::FileIdentity;
    use super::*;
    use crate::recent::tests::temp_dir;

    fn reservation() -> StagingReservation {
        StagingReservation {
            library: "synthetic library".into(),
            operation_id: "7290a837-8dc1-4270-9afe-346bba18fd0d".into(),
            original: FileVersion::observed(
                FileIdentity {
                    scope: "fixture".into(),
                    value: "source-object".into(),
                },
                b"synthetic source",
            ),
            candidate_digest: [42; 32],
            location_reference: "synthetic original location".into(),
            slot_reference: "synthetic staging slot".into(),
            changes_credentials: false,
            discarding: false,
        }
    }

    fn prepared(reservation: &StagingReservation) -> Record {
        Record {
            library: reservation.library.clone(),
            location_reference: reservation.location_reference.clone(),
            original: reservation.original.clone(),
            staged_reference: reservation.slot_reference.clone(),
            staged: FileVersion {
                identity: FileIdentity {
                    scope: "fixture".into(),
                    value: "candidate-object".into(),
                },
                digest: reservation.candidate_digest,
            },
            changes_credentials: false,
            discarding: false,
        }
    }

    #[test]
    fn reservation_survives_a_new_process_without_a_staged_file_or_receipt() {
        const CHILD_ID: &str = "KEELUNE_TEST_STAGING_RESERVATION_CHILD_ID";
        const EXPECT_BUSY: &str = "KEELUNE_TEST_STAGING_EXECUTION_BUSY";
        let directory = |id| std::env::temp_dir().join(format!("keelune-staging-test-{id}"));
        let reservation = reservation();
        if let Ok(id) = std::env::var(CHILD_ID) {
            let store = Store::new(directory(Uuid::parse_str(&id).unwrap()));
            if std::env::var_os(EXPECT_BUSY).is_some() {
                assert!(matches!(
                    store.acquire_execution(&reservation.library),
                    Err(Error::Busy)
                ));
                return;
            }
            let _execution = store.acquire_execution(&reservation.library).unwrap();
            // The caller did not report a stage. This record also identifies
            // the slot after a partial write or a lost completed-stage receipt.
            assert!(
                store
                    .staging_reservation(&reservation.library)
                    .is_ok_and(|stored| stored.as_ref() == Some(&reservation))
            );
            store.reserve_staging(&reservation).unwrap();
            assert!(store.get(&reservation.library).unwrap().is_none());
            store.clear_staging(&reservation).unwrap();
            return;
        }

        let id = Uuid::new_v4();
        let directory = directory(id);
        let store = Store::new(directory.clone());
        assert!(
            store
                .staging_reservation(&reservation.library)
                .unwrap()
                .is_none()
        );
        let execution = store.acquire_execution(&reservation.library).unwrap();
        store.reserve_staging(&reservation).unwrap();
        let name = concat!(
            module_path!(),
            "::reservation_survives_a_new_process_without_a_staged_file_or_receipt",
        );
        let (_, test) = name.split_once("::").unwrap();
        let run_child = |expect_busy| {
            let mut child = std::process::Command::new(std::env::current_exe().unwrap());
            child.args(["--exact", test]).env(CHILD_ID, id.to_string());
            if expect_busy {
                child.env(EXPECT_BUSY, "1");
            }
            assert!(child.output().unwrap().status.success());
        };
        run_child(true);
        drop(execution);
        run_child(false);
        assert!(
            store
                .staging_reservation(&reservation.library)
                .unwrap()
                .is_none()
        );
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn concurrent_stores_exclude_the_same_library_without_blocking_another() {
        let directory = temp_dir();
        let first = Store::new(directory.clone());
        let second = Store::new(directory.clone());
        let active = first.acquire_execution("one library").unwrap();
        assert!(matches!(
            second.acquire_execution("one library"),
            Err(Error::Busy)
        ));
        assert!(second.acquire_execution("another library").is_ok());
        drop(active);
        assert!(second.acquire_execution("one library").is_ok());
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn a_slot_marked_for_discard_cannot_be_promoted_after_reopen() {
        let directory = temp_dir();
        let store = Store::new(directory.clone());
        let reservation = reservation();
        let prepared = prepared(&reservation);
        let _execution = store.acquire_execution(&reservation.library).unwrap();
        store.reserve_staging(&reservation).unwrap();
        let mut evidence = Evidence::Reserved(reservation.clone());
        store.mark_discarding(&mut evidence).unwrap();
        let fresh = Store::new(directory.clone());
        let Evidence::Reserved(marked) = fresh.evidence(&reservation.library).unwrap().unwrap()
        else {
            panic!("expected a durable reserved slot")
        };
        assert!(marked.discarding);
        assert_eq!(
            fresh.promote_staging(&marked, &prepared),
            Err(Error::Conflict)
        );
        assert_eq!(fresh.clear_staging(&reservation), Err(Error::Conflict));
        fresh.clear_staging(&marked).unwrap();
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn a_prepared_slot_marked_for_discard_never_authorizes_publication() {
        let directory = temp_dir();
        let store = Store::new(directory.clone());
        let reservation = reservation();
        let prepared = prepared(&reservation);
        let _execution = store.acquire_execution(&reservation.library).unwrap();
        store.reserve_staging(&reservation).unwrap();
        store.promote_staging(&reservation, &prepared).unwrap();
        let mut evidence = Evidence::Prepared(prepared.clone());
        store.mark_discarding(&mut evidence).unwrap();
        let fresh = Store::new(directory.clone());
        let Evidence::Prepared(marked) = fresh.evidence(&reservation.library).unwrap().unwrap()
        else {
            panic!("expected a durable prepared record")
        };
        assert!(marked.discarding);
        assert_eq!(
            marked.reconcile(Some(&prepared.original), Some(&prepared.staged)),
            super::super::Decision::StageUnavailable
        );
        assert_eq!(fresh.clear(&prepared), Err(Error::Conflict));
        fresh.clear(&marked).unwrap();
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn stale_operation_or_slot_cannot_replace_or_clear_an_active_reservation() {
        let directory = temp_dir();
        let store = Store::new(directory.clone());
        let reservation = reservation();
        store.reserve_staging(&reservation).unwrap();

        let mut changed_operation = reservation.clone();
        changed_operation.operation_id = "8429e81d-2040-4a33-9cc7-7328159c2d93".into();
        let mut changed_slot = reservation.clone();
        changed_slot.slot_reference = "unrelated stage slot".into();
        for stale in [&changed_operation, &changed_slot] {
            assert_eq!(store.reserve_staging(stale), Err(Error::Conflict));
            assert_eq!(store.clear_staging(stale), Err(Error::Conflict));
        }
        assert!(
            store
                .staging_reservation(&reservation.library)
                .is_ok_and(|stored| stored.as_ref() == Some(&reservation))
        );

        store.clear_staging(&reservation).unwrap();
        store.clear_staging(&reservation).unwrap();
        store.reserve_staging(&changed_operation).unwrap();
        assert_eq!(store.clear_staging(&reservation), Err(Error::Conflict));
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn a_prepared_record_cannot_be_replaced_by_a_new_reservation() {
        let directory = temp_dir();
        let store = Store::new(directory.clone());
        let reservation = reservation();
        let prepared = prepared(&reservation);
        store.remember(&prepared).unwrap();
        assert_eq!(store.reserve_staging(&reservation), Err(Error::Conflict));
        assert!(
            store
                .staging_reservation(&reservation.library)
                .unwrap()
                .is_none()
        );
        assert!(
            store
                .get(&reservation.library)
                .is_ok_and(|record| record == Some(prepared))
        );
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn promotion_requires_the_exact_reservation_and_candidate() {
        let directory = temp_dir();
        let store = Store::new(directory.clone());
        let reservation = reservation();
        let prepared = prepared(&reservation);
        assert_eq!(
            store.promote_staging(&reservation, &prepared),
            Err(Error::Conflict)
        );
        store.reserve_staging(&reservation).unwrap();
        let mut different_original = prepared.original.clone();
        different_original.digest[0] ^= 1;
        let mut different_candidate = prepared.staged.clone();
        different_candidate.digest[0] ^= 1;
        for wrong in [
            Record {
                library: "different library".into(),
                ..prepared.clone()
            },
            Record {
                original: different_original,
                ..prepared.clone()
            },
            Record {
                location_reference: "different location".into(),
                ..prepared.clone()
            },
            Record {
                staged_reference: "different slot".into(),
                ..prepared.clone()
            },
            Record {
                staged: different_candidate,
                ..prepared.clone()
            },
        ] {
            assert_eq!(
                store.promote_staging(&reservation, &wrong),
                Err(Error::Conflict)
            );
            assert!(store.get(&reservation.library).unwrap().is_none());
            assert!(
                store
                    .staging_reservation(&reservation.library)
                    .is_ok_and(|stored| stored.as_ref() == Some(&reservation))
            );
        }

        let lock = store.lock().unwrap().unwrap();
        assert_eq!(
            store.promote_staging(&reservation, &prepared),
            Err(Error::Busy)
        );
        drop(lock);
        store.promote_staging(&reservation, &prepared).unwrap();
        assert!(
            store
                .get(&reservation.library)
                .is_ok_and(|stored| stored.as_ref() == Some(&prepared))
        );
        assert!(
            store
                .staging_reservation(&reservation.library)
                .unwrap()
                .is_none()
        );
        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn promotion_can_finish_after_the_matching_prepared_record_was_written() {
        let directory = temp_dir();
        let store = Store::new(directory.clone());
        let reservation = reservation();
        let prepared = prepared(&reservation);
        let mut other_operation = reservation.clone();
        other_operation.operation_id = "a54d62fd-9675-4ba1-9f56-75e166b6b44b".into();
        let mut other_prepared = prepared.clone();
        other_prepared.staged.identity.value = "other-candidate-object".into();

        store.reserve_staging(&reservation).unwrap();
        store.remember(&prepared).unwrap(); // Simulate interruption before the reservation was removed.
        assert_eq!(
            store.promote_staging(&other_operation, &prepared),
            Err(Error::Conflict)
        );
        assert_eq!(
            store.promote_staging(&reservation, &other_prepared),
            Err(Error::Conflict)
        );
        assert!(
            store
                .staging_reservation(&reservation.library)
                .is_ok_and(|stored| stored.as_ref() == Some(&reservation))
        );
        store.promote_staging(&reservation, &prepared).unwrap();
        assert!(
            store
                .staging_reservation(&reservation.library)
                .unwrap()
                .is_none()
        );
        assert!(
            store
                .get(&reservation.library)
                .is_ok_and(|stored| stored.as_ref() == Some(&prepared))
        );
        fs::remove_dir_all(directory).unwrap();
    }
}
