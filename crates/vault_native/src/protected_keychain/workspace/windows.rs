//! Durable non-secret Windows quick-unlock metadata. Core owns the records and
//! their publication fences. This adapter supplies bounded Win32 writes.
use super::{DirectoryGate, DirectoryIdentity, MAX_WORKSPACES, attach_ports, directory_gate};
use crate::document_entry::windows_publication::{prepare_replacement, transaction_file_stamp};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    fs::{self, File, OpenOptions},
    io::{ErrorKind, Write},
    os::windows::fs::MetadataExt,
    path::Path,
    sync::Arc,
};
use vault_application::{
    CoreHost, SessionToken,
    quick_unlock::{
        CONFIGURATION_RECORD_BYTES, EnrollmentConfigurationPublication,
        EnrollmentConfigurationRecord as Config, EnrollmentConfigurationStore, EnrollmentIntent,
        EnrollmentJournal, EnrollmentJournalPhase, EnrollmentJournalPublication,
        EnrollmentJournalRecord as Record, EnrollmentRetirementPublication,
        EnrollmentSourceIdentity, JOURNAL_RECORD_BYTES, QuickUnlockConfigurationPublication,
    },
    storage::StorageError,
};
use vault_domain::CoreError;
use vault_storage::{
    enrollment_proofs::{journal_transition, non_active_enrollment},
    windows_transaction::{
        ReplacementConflict, WindowsFileStamp, WindowsMetadataDirectory, WindowsReplacement,
        open_rename_source, rename_noreplace, snapshot_matches,
    },
};

const ROWS: &str = "enrollment.rows";
const CANDIDATE: &str = ".enrollment.candidate";
const PREVIOUS: &str = ".enrollment.previous";
const DISPLACED: &str = ".enrollment.displaced";
const DISPLACEMENT_HEADER: usize = 24;
const HEADER: usize = 12;
const CHECKSUM: usize = 32;
const JOURNAL: &[u8; 8] = b"KLWJR001";
const CONFIGURATION: &[u8; 8] = b"KLWCF001";

fn storage(error: StorageError) -> CoreError {
    match error {
        StorageError::Conflict => CoreError::Conflict,
        StorageError::NotFound => CoreError::NotFound,
        StorageError::ResourceLimit => CoreError::ResourceLimit,
        StorageError::InvalidLocator => CoreError::InvalidArgument,
        _ => CoreError::Internal,
    }
}

fn recoverable_io(error: std::io::Error) -> CoreError {
    if error.kind() == ErrorKind::AlreadyExists
        || error
            .get_ref()
            .is_some_and(|source| source.is::<ReplacementConflict>())
    {
        CoreError::Conflict
    } else {
        CoreError::Internal
    }
}

struct Metadata {
    directory: WindowsMetadataDirectory,
    gate: Arc<DirectoryGate>,
}

impl Metadata {
    fn open(path: &Path) -> Result<(DirectoryIdentity, Self), CoreError> {
        let directory = WindowsMetadataDirectory::open(path).map_err(storage)?;
        let stamp = transaction_file_stamp(directory.handle()).map_err(storage)?;
        let identity = DirectoryIdentity::new(stamp.volume, stamp.file_id);
        Ok((
            identity,
            Self {
                directory,
                gate: directory_gate(identity)?,
            },
        ))
    }

    fn locked<T>(&self, action: impl FnOnce() -> Result<T, CoreError>) -> Result<T, CoreError> {
        let _process = self.gate.lock().map_err(|_| CoreError::Internal)?;
        let _file = self.directory.lock().map_err(storage)?;
        self.directory.sync().map_err(storage)?;
        action()
    }

    fn read<const WIDTH: usize>(
        &self,
        format: &[u8; 8],
    ) -> Result<Option<(Vec<u8>, File)>, CoreError> {
        let limit = HEADER + CHECKSUM + WIDTH * MAX_WORKSPACES;
        match self.directory.read(ROWS, limit) {
            Ok(row) => return Ok(Some(row)),
            Err(StorageError::NotFound) => {}
            Err(error) => return Err(storage(error)),
        }

        let (proof, _proof_file) = match self.directory.read(PREVIOUS, limit + DISPLACEMENT_HEADER)
        {
            Ok(row) => row,
            Err(StorageError::NotFound) => {
                let displaced = self.directory.child(DISPLACED).map_err(storage)?;
                return match fs::symlink_metadata(displaced) {
                    Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
                    _ => Err(CoreError::Conflict),
                };
            }
            Err(error) => return Err(storage(error)),
        };
        let (identity, previous) = proof
            .split_at_checked(DISPLACEMENT_HEADER)
            .ok_or(CoreError::Conflict)?;
        validate_rows::<WIDTH>(previous, format).map_err(|_| CoreError::Conflict)?;
        let (displaced, displaced_file) =
            self.directory.read(DISPLACED, limit).map_err(|error| {
                if error == StorageError::NotFound {
                    CoreError::Conflict
                } else {
                    storage(error)
                }
            })?;
        let stamp = transaction_file_stamp(&displaced_file).map_err(storage)?;
        if displaced != previous || identity != displacement_identity(&stamp) {
            return Err(CoreError::Conflict);
        }
        let (candidate, _candidate_file) =
            self.directory.read(CANDIDATE, limit).map_err(storage)?;
        validate_rows::<WIDTH>(&candidate, format)?;
        drop(displaced_file);

        let source = self.directory.child(DISPLACED).map_err(storage)?;
        let target = self.directory.child(ROWS).map_err(storage)?;
        let file = open_rename_source(&source).map_err(recoverable_io)?;
        if transaction_file_stamp(&file).map_err(storage)? != stamp
            || !snapshot_matches(&file, Sha256::digest(previous).into()).map_err(recoverable_io)?
        {
            return Err(CoreError::Conflict);
        }
        rename_noreplace(&file, &target).map_err(recoverable_io)?;
        drop(file);
        self.directory.sync().map_err(storage)?;
        self.directory.read(ROWS, limit).map(Some).map_err(storage)
    }

    fn discard(&self, name: &str) -> Result<(), CoreError> {
        let path = self.directory.child(name).map_err(storage)?;
        match fs::symlink_metadata(&path) {
            Ok(metadata) if metadata.is_file() && metadata.file_attributes() & 0x400 == 0 => {
                fs::remove_file(path).map_err(recoverable_io)
            }
            Ok(_) => Err(CoreError::Conflict),
            Err(error) if error.kind() == ErrorKind::NotFound => Ok(()),
            Err(error) => Err(recoverable_io(error)),
        }
    }

    fn stage(&self, path: &Path, bytes: &[u8]) -> Result<(), CoreError> {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(path)
            .map_err(recoverable_io)?;
        file.write_all(bytes)
            .and_then(|()| file.sync_all())
            .map_err(recoverable_io)
    }

    fn replace(
        &self,
        old: Option<(Vec<u8>, File)>,
        next: &[u8],
        publish: impl FnOnce(&mut dyn FnMut() -> Result<(), CoreError>) -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        for name in [CANDIDATE, DISPLACED, PREVIOUS] {
            self.discard(name)?;
        }
        let from = self.directory.child(CANDIDATE).map_err(storage)?;
        let to = self.directory.child(ROWS).map_err(storage)?;
        let displaced = self.directory.child(DISPLACED).map_err(storage)?;
        self.stage(&from, next)?;
        let candidate_hash = Sha256::digest(next).into();

        if let Some((bytes, file)) = old {
            let original_identity = transaction_file_stamp(&file).map_err(storage)?;
            drop(file);
            let backup = self.directory.child(PREVIOUS).map_err(storage)?;
            self.stage(&backup, &displacement_proof(&original_identity, &bytes))?;
            self.directory.sync().map_err(storage)?;
            let prepared = prepare_replacement(
                WindowsReplacement {
                    from: &from,
                    to: &to,
                    displaced: &displaced,
                    original_hash: Sha256::digest(bytes).into(),
                    original_identity,
                    candidate_hash,
                },
                || Ok(()),
            )
            .map_err(recoverable_io)?;
            publish(&mut || prepared.commit(|| Ok(())).map_err(recoverable_io))?;
        } else {
            let file = open_rename_source(&from).map_err(recoverable_io)?;
            if !snapshot_matches(&file, candidate_hash).map_err(recoverable_io)? {
                return Err(CoreError::Conflict);
            }
            publish(&mut || rename_noreplace(&file, &to).map_err(recoverable_io))?;
        }

        self.directory.sync().map_err(storage)?;
        let (actual, file) = self.directory.read(ROWS, next.len()).map_err(storage)?;
        if actual != next {
            return Err(CoreError::Conflict);
        }
        drop(file);
        self.discard(DISPLACED)?;
        self.discard(PREVIOUS)?;
        self.directory.sync().map_err(storage)
    }
}

fn displacement_identity(stamp: &WindowsFileStamp) -> [u8; DISPLACEMENT_HEADER] {
    let mut identity = [0; DISPLACEMENT_HEADER];
    identity[..8].copy_from_slice(&stamp.volume.to_le_bytes());
    identity[8..].copy_from_slice(&stamp.file_id);
    identity
}

fn displacement_proof(stamp: &WindowsFileStamp, bytes: &[u8]) -> Vec<u8> {
    let mut proof = Vec::with_capacity(DISPLACEMENT_HEADER + bytes.len());
    proof.extend_from_slice(&displacement_identity(stamp));
    proof.extend_from_slice(bytes);
    proof
}

type Rows<T> = BTreeMap<[u8; 32], T>;

fn validate_rows<const WIDTH: usize>(input: &[u8], format: &[u8; 8]) -> Result<usize, CoreError> {
    if input.len() < HEADER + CHECKSUM || &input[..8] != format {
        return Err(CoreError::InvalidArgument);
    }
    let count = u32::from_le_bytes(input[8..HEADER].try_into().unwrap()) as usize;
    if count > MAX_WORKSPACES {
        return Err(CoreError::ResourceLimit);
    }
    let end = HEADER + count * WIDTH;
    if input.len() != end + CHECKSUM || input[end..] != Sha256::digest(&input[..end])[..] {
        return Err(CoreError::Conflict);
    }
    Ok(end)
}

fn decode<const WIDTH: usize, T>(
    input: Option<&[u8]>,
    format: &[u8; 8],
    row: impl Fn(&[u8]) -> Result<([u8; 32], T), CoreError>,
) -> Result<Rows<T>, CoreError> {
    let mut rows = Rows::new();
    let Some(input) = input else {
        return Ok(rows);
    };
    let end = validate_rows::<WIDTH>(input, format)?;
    for bytes in input[HEADER..end].chunks_exact(WIDTH) {
        let (id, record) = row(bytes)?;
        if rows.insert(id, record).is_some() {
            return Err(CoreError::Conflict);
        }
    }
    Ok(rows)
}

fn encode<const WIDTH: usize, T>(
    rows: &Rows<T>,
    format: &[u8; 8],
    row: impl Fn(T) -> [u8; WIDTH],
) -> Result<Vec<u8>, CoreError>
where
    T: Copy,
{
    if rows.len() > MAX_WORKSPACES {
        return Err(CoreError::ResourceLimit);
    }
    let mut bytes = Vec::with_capacity(HEADER + CHECKSUM + rows.len() * WIDTH);
    bytes.extend_from_slice(format);
    bytes.extend_from_slice(&(rows.len() as u32).to_le_bytes());
    for value in rows.values() {
        bytes.extend_from_slice(&row(*value));
    }
    let checksum = Sha256::digest(&bytes);
    bytes.extend_from_slice(&checksum);
    Ok(bytes)
}

struct Journal(Metadata);

impl Journal {
    fn decode(input: Option<&[u8]>) -> Result<Rows<Record>, CoreError> {
        decode::<JOURNAL_RECORD_BYTES, _>(input, JOURNAL, |bytes| {
            let row = Record::decode(bytes)?;
            Ok((row.intent().record().identifier(), row))
        })
    }
}

impl EnrollmentJournal for Journal {
    fn persist(
        &self,
        next: Record,
        publication: &EnrollmentJournalPublication<'_>,
    ) -> Result<(), CoreError> {
        self.0.locked(|| {
            let old = self.0.read::<JOURNAL_RECORD_BYTES>(JOURNAL)?;
            let mut rows = Self::decode(old.as_ref().map(|(data, _)| data.as_slice()))?;
            let id = next.intent().record().identifier();
            journal_transition(rows.get(&id).copied(), next)?;
            if next.phase() == EnrollmentJournalPhase::Retired {
                rows.remove(&id);
            } else {
                rows.insert(id, next);
            }
            let next = encode(&rows, JOURNAL, Record::encode)?;
            self.0
                .replace(old, &next, |write| publication.publish(write))
        })
    }

    fn load(&self) -> Result<Vec<Record>, CoreError> {
        self.0.locked(|| {
            let current = self.0.read::<JOURNAL_RECORD_BYTES>(JOURNAL)?;
            Ok(
                Self::decode(current.as_ref().map(|(data, _)| data.as_slice()))?
                    .into_values()
                    .collect(),
            )
        })
    }
}

struct Configuration(Metadata);

impl Configuration {
    fn decode(input: Option<&[u8]>) -> Result<Rows<Config>, CoreError> {
        decode::<CONFIGURATION_RECORD_BYTES, _>(input, CONFIGURATION, |bytes| {
            let row = Config::decode(bytes)?;
            Ok((row.source().bytes(), row))
        })
    }
}

impl EnrollmentConfigurationStore for Configuration {
    fn with_non_active_enrollment(
        &self,
        intent: EnrollmentIntent,
        publication: &EnrollmentRetirementPublication<'_>,
    ) -> Result<(), CoreError> {
        self.0.locked(|| {
            let current = self.0.read::<CONFIGURATION_RECORD_BYTES>(CONFIGURATION)?;
            let rows = Self::decode(current.as_ref().map(|(data, _)| data.as_slice()))?;
            non_active_enrollment(
                *rows
                    .get(&intent.source().bytes())
                    .ok_or(CoreError::NotFound)?,
                intent,
            )?;
            publication.retire()
        })
    }

    fn with_exact_current(
        &self,
        expected: Config,
        publication: &QuickUnlockConfigurationPublication<'_>,
    ) -> Result<SessionToken, CoreError> {
        self.0.locked(|| {
            let current = self.0.read::<CONFIGURATION_RECORD_BYTES>(CONFIGURATION)?;
            let rows = Self::decode(current.as_ref().map(|(data, _)| data.as_slice()))?;
            if rows.get(&expected.source().bytes()) != Some(&expected) {
                return Err(CoreError::Conflict);
            }
            publication.publish()
        })
    }

    fn load(&self) -> Result<Vec<Config>, CoreError> {
        self.0.locked(|| {
            let current = self.0.read::<CONFIGURATION_RECORD_BYTES>(CONFIGURATION)?;
            Ok(
                Self::decode(current.as_ref().map(|(data, _)| data.as_slice()))?
                    .into_values()
                    .collect(),
            )
        })
    }

    fn persist(
        &self,
        expected: Option<Config>,
        next: Config,
        publication: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError> {
        self.0.locked(|| {
            let old = self.0.read::<CONFIGURATION_RECORD_BYTES>(CONFIGURATION)?;
            let mut rows = Self::decode(old.as_ref().map(|(data, _)| data.as_slice()))?;
            let id = next.source().bytes();
            let current = rows.get(&id).copied();
            if current != expected && current != Some(next) {
                return Err(CoreError::Conflict);
            }
            rows.insert(id, next);
            let next = encode(&rows, CONFIGURATION, Config::encode)?;
            self.0
                .replace(old, &next, |write| publication.publish(write))
        })
    }
}

pub(crate) fn attach(
    owner: u64,
    source: u64,
    host: Arc<CoreHost>,
    stable: EnrollmentSourceIdentity,
    journal: &Path,
    configuration: &Path,
) -> Result<(), CoreError> {
    let (journal_identity, journal) = Metadata::open(journal)?;
    let (configuration_identity, configuration) = Metadata::open(configuration)?;
    attach_ports(
        owner,
        source,
        host,
        stable,
        (journal_identity, Arc::new(Journal(journal))),
        (
            configuration_identity,
            Arc::new(Configuration(configuration)),
        ),
    )
}

/// Trusted Win32 adapter supplies existing app-private directories and an
/// exact selected document. The callback table is copied and retained by Rust.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_quick_source_attach(
    owner: u64,
    source: u64,
    selection: *const u8,
    selection_len: usize,
    directory: *const u8,
    directory_len: usize,
    callbacks: *const crate::protected_keychain::callbacks::KlProtectedKeychainCallbacks,
) -> u32 {
    use crate::{Status, bytes, guard};
    guard(|| {
        let text = |pointer, len| {
            std::str::from_utf8(unsafe { bytes(pointer, len, 128 * 1024)? })
                .map_err(|_| Status::InvalidArgument)
        };
        let selection = text(selection, selection_len)?;
        let directory = Path::new(text(directory, directory_len)?);
        if !directory.is_absolute() || directory.as_os_str().to_string_lossy().contains('\0') {
            return Err(Status::InvalidArgument);
        }
        let stable = crate::document_entry::windows_quick_identity(owner, source, selection)?;
        match super::get(owner, source) {
            Ok(workspace) if workspace.stable_identity() == stable => {}
            Ok(_) => return Err(Status::Conflict),
            Err(CoreError::NotFound) => {
                let host = crate::hosts().get(owner)?;
                let status = unsafe {
                    crate::protected_keychain::registration::kl_quick_platform_register(
                        owner, source, callbacks,
                    )
                };
                if status != Status::Ok as u32 {
                    return Err(if status == Status::Conflict as u32 {
                        Status::Conflict
                    } else {
                        Status::StorageUnavailable
                    });
                }
                if let Err(error) = attach(
                    owner,
                    source,
                    host,
                    stable,
                    &directory.join("Journal"),
                    &directory.join("Configuration"),
                ) {
                    crate::protected_keychain::registration::clear(Some(owner), Some(source), true);
                    return Err(error.into());
                }
            }
            Err(error) => return Err(error.into()),
        }
        // Admit the persisted journal before the document workflow prepares
        // its unlock attempt and decides whether it can lend a writable scope.
        super::ensure_cold_ready(owner, source)
            .map(|_| ())
            .map_err(Status::from)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_quick_metadata_reopens_and_settles_incomplete_publication() {
        let directory = tempfile::tempdir().unwrap();
        let (identity, store) = Metadata::open(directory.path()).unwrap();
        let stable = EnrollmentSourceIdentity::new([1; 32]).unwrap();
        let first = Config::disabled(stable, 1, 1).unwrap();
        let second = Config::disabled(stable, 2, 2).unwrap();
        let bytes = |record| {
            encode(
                &Rows::from([(stable.bytes(), record)]),
                CONFIGURATION,
                Config::encode,
            )
            .unwrap()
        };
        let first_bytes = bytes(first);
        let next = bytes(second);

        store
            .locked(|| store.replace(None, &first_bytes, |write| write()))
            .unwrap();
        store
            .locked(|| {
                let old = store.read::<CONFIGURATION_RECORD_BYTES>(CONFIGURATION)?;
                assert_eq!(
                    store.replace(old, &next, |_| Err(CoreError::StaleEpoch)),
                    Err(CoreError::StaleEpoch)
                );
                Ok(())
            })
            .unwrap();
        drop(store);

        let (reopened_identity, reopened) = Metadata::open(directory.path()).unwrap();
        assert!(reopened_identity == identity);
        assert!(reopened.directory.child(CANDIDATE).unwrap().exists());
        assert!(Configuration(reopened).load().unwrap() == [first]);

        let (_, reopened) = Metadata::open(directory.path()).unwrap();
        reopened
            .locked(|| {
                let old = reopened.read::<CONFIGURATION_RECORD_BYTES>(CONFIGURATION)?;
                assert_eq!(
                    reopened.replace(old, &next, |write| {
                        write()?;
                        Err(CoreError::Internal)
                    }),
                    Err(CoreError::Internal)
                );
                Ok(())
            })
            .unwrap();
        drop(reopened);

        let (_, reopened) = Metadata::open(directory.path()).unwrap();
        assert!(Configuration(reopened).load().unwrap() == [second]);
    }

    #[test]
    fn windows_quick_metadata_restores_previous_rows_after_displacement() {
        let directory = tempfile::tempdir().unwrap();
        let (_, store) = Metadata::open(directory.path()).unwrap();
        let stable = EnrollmentSourceIdentity::new([1; 32]).unwrap();
        let previous = Config::disabled(stable, 1, 1).unwrap();
        let next = Config::disabled(stable, 2, 2).unwrap();
        let bytes = |record| {
            encode(
                &Rows::from([(stable.bytes(), record)]),
                CONFIGURATION,
                Config::encode,
            )
            .unwrap()
        };
        let rows = store.directory.child(ROWS).unwrap();
        let candidate = store.directory.child(CANDIDATE).unwrap();
        let backup = store.directory.child(PREVIOUS).unwrap();
        let displaced = store.directory.child(DISPLACED).unwrap();
        store.stage(&rows, &bytes(previous)).unwrap();
        let original = open_rename_source(&rows).unwrap();
        let stamp = transaction_file_stamp(&original).unwrap();
        store
            .stage(&backup, &displacement_proof(&stamp, &bytes(previous)))
            .unwrap();
        store.stage(&candidate, &bytes(next)).unwrap();
        store.directory.sync().unwrap();
        let external = rows.with_extension("external");
        rename_noreplace(&original, &external).unwrap();
        assert!(matches!(
            store.locked(|| store.read::<CONFIGURATION_RECORD_BYTES>(CONFIGURATION)),
            Err(CoreError::Conflict),
        ));
        assert!(!rows.exists());
        rename_noreplace(&original, &displaced).unwrap();
        drop(original);
        drop(store);

        let (_, reopened) = Metadata::open(directory.path()).unwrap();
        assert!(Configuration(reopened).load().unwrap() == [previous]);
        assert!(candidate.exists());
        assert!(!displaced.exists());
        assert!(backup.exists());
    }

    #[test]
    fn windows_quick_metadata_lock_excludes_another_handle_and_rejects_corruption() {
        let directory = tempfile::tempdir().unwrap();
        let (_, first) = Metadata::open(directory.path()).unwrap();
        let (_, other) = Metadata::open(directory.path()).unwrap();
        assert!(Arc::ptr_eq(&first.gate, &other.gate));
        let lock = first.directory.lock().unwrap();
        assert!(matches!(
            other.directory.lock(),
            Err(StorageError::Conflict)
        ));
        drop(lock);
        fs::write(first.directory.child(ROWS).unwrap(), b"partial").unwrap();
        assert!(matches!(
            Configuration(other).load(),
            Err(CoreError::InvalidArgument)
        ));
    }
}
