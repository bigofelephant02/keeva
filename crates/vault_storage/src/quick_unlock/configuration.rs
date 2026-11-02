//! Non-secret source configuration CAS. Use a separate private directory from
//! the enrollment journal. Final rows alone are authoritative after a restart.
use super::*;
use vault_application::quick_unlock::{
    EnrollmentConfigurationPublication, EnrollmentConfigurationRecord as Config,
    EnrollmentConfigurationStore, EnrollmentRetirementPublication,
    QuickUnlockConfigurationPublication,
};
const BYTES: usize = 168;

pub struct FileEnrollmentConfiguration<'a> {
    io: FileEnrollmentJournal<'a>,
}
struct ConfigurationGroup {
    final_row: Option<(Config, FileRow)>,
    stage: Option<(String, [u8; 32], [u8; 32], FileRow)>,
}
type ConfigurationGroups = BTreeMap<[u8; 32], ConfigurationGroup>;
fn source(row: Config) -> [u8; 32] {
    row.encode()[40..72]
        .try_into()
        .expect("fixed config source")
}
fn digest(bytes: &[u8]) -> [u8; 32] {
    Sha256::digest(bytes).into()
}
fn final_name(id: [u8; 32]) -> String {
    format!("config-{}.record", hex(id))
}
fn stage_name(id: [u8; 32], expected: Option<Config>, next: Config) -> String {
    format!(
        "configstage-{}-{}-{}.candidate",
        hex(id),
        hex(expected.map_or([0; 32], |r| digest(&r.encode()))),
        hex(digest(&next.encode()))
    )
}
type StageIdentity = ([u8; 32], [u8; 32], [u8; 32]);
fn stage_parts(name: &str) -> Result<StageIdentity, CoreError> {
    let parts: Vec<_> = name
        .strip_prefix("configstage-")
        .and_then(|v| v.strip_suffix(".candidate"))
        .ok_or(CoreError::InvalidArgument)?
        .split('-')
        .collect();
    if parts.len() != 3 {
        return Err(CoreError::InvalidArgument);
    }
    Ok((
        parse_hex(parts[0])?,
        parse_hex(parts[1])?,
        parse_hex(parts[2])?,
    ))
}
impl<'a> FileEnrollmentConfiguration<'a> {
    pub fn with_namespace(
        directory: BorrowedFd<'a>,
        authority: &'a dyn NamespaceFence,
        namespace: &'a dyn EnrollmentAtomicNamespace,
    ) -> Result<Self, CoreError> {
        Ok(Self {
            io: FileEnrollmentJournal::with_namespace(directory, authority, namespace)?,
        })
    }
    fn scan(&self) -> Result<ConfigurationGroups, CoreError> {
        let mut groups: ConfigurationGroups = BTreeMap::new();
        let mut count = 0;
        for entry in fs::Dir::read_from(self.io.directory).map_err(|e| self.io.io(e))? {
            let entry = entry.map_err(|e| self.io.io(e))?;
            let bytes = entry.file_name().to_bytes();
            if bytes == b"." || bytes == b".." {
                continue;
            }
            count += 1;
            if count > MAX_ENTRIES {
                return Err(CoreError::ResourceLimit);
            }
            let name = std::str::from_utf8(bytes).map_err(|_| CoreError::InvalidArgument)?;
            if name == LOCK {
                continue;
            }
            if let Some(id) = name
                .strip_prefix("config-")
                .and_then(|v| v.strip_suffix(".record"))
            {
                let id = parse_hex(id)?;
                let file = self.io.read_file_bounded(name, BYTES)?;
                let row = Config::decode(&file.bytes)?;
                if source(row) != id {
                    return Err(CoreError::Conflict);
                }
                let group = groups.entry(id).or_insert_with(|| ConfigurationGroup {
                    final_row: None,
                    stage: None,
                });
                if group.final_row.is_some() {
                    return Err(CoreError::Conflict);
                }
                group.final_row = Some((row, file));
            } else {
                let (id, expected, next) = stage_parts(name)?;
                let file = self.io.read_file_bounded(name, BYTES)?;
                // Partial candidates never grant configuration. Their source name still
                // prevents crossing namespaces; a complete row must match either CAS side
                // (EXCHANGE leaves the old expected row in this candidate).
                if file.bytes.len() > 40
                    && file.bytes[40..file.bytes.len().min(72)]
                        != id[..file.bytes.len().min(72) - 40]
                {
                    return Err(CoreError::Conflict);
                }
                if file.bytes.len() == BYTES {
                    let row = Config::decode(&file.bytes)?;
                    let hash = digest(&file.bytes);
                    if source(row) != id || (hash != expected && hash != next) {
                        return Err(CoreError::Conflict);
                    }
                }
                let group = groups.entry(id).or_insert_with(|| ConfigurationGroup {
                    final_row: None,
                    stage: None,
                });
                if group.stage.is_some() {
                    return Err(CoreError::Conflict);
                }
                group.stage = Some((name.to_owned(), expected, next, file));
            }
        }
        if groups.len() > MAX_ACTIVE {
            return Err(CoreError::ResourceLimit);
        }
        Ok(groups)
    }
    fn remove_stage(&self, name: &str) -> Result<(), CoreError> {
        let (_, tail) = self.io.mutation(EnrollmentNamespace::Remove(name))?;
        if let Some(error) = tail {
            return Err(self.io.io(error));
        }
        self.io.sync()
    }
    fn persist_with(
        &self,
        expected: Option<Config>,
        next: Config,
        publish: impl FnOnce(&mut dyn FnMut() -> Result<(), CoreError>) -> Result<(), CoreError>,
    ) -> Result<(), CoreError> {
        self.io.locked(|| {
            let id = source(next);
            if expected.is_some_and(|r| source(r) != id) {
                return Err(CoreError::Conflict);
            }
            let groups = self.scan()?;
            let group = groups.get(&id);
            let old = group.and_then(|g| g.final_row.as_ref());
            let current = old.map(|(r, _)| *r);
            // A lost durable ACK may leave exactly next already published. A third
            // configuration is never accepted as a retry or overwritten.
            if current != expected && current != Some(next) {
                return Err(CoreError::Conflict);
            }
            if group.is_none() && groups.len() >= MAX_ACTIVE {
                return Err(CoreError::ResourceLimit);
            }
            let name = final_name(id);
            let candidate = stage_name(id, expected, next);
            let mut prior = group.and_then(|g| g.stage.as_ref());
            if let Some((stage, expected_hash, new_hash, file)) = prior
                && stage != &candidate
            {
                let current_hash = current.map_or([0; 32], |r| digest(&r.encode()));
                // The final row proves either an abandoned staged CAS or
                // an already-published CAS. Candidates never become state;
                // they may be retired before a fresh authenticated request.
                if current_hash != *new_hash && current_hash != *expected_hash {
                    return Err(CoreError::Conflict);
                }
                let check = self.io.read_file_bounded(stage, BYTES)?;
                if check.bytes != file.bytes || check.stamp != file.stamp {
                    return Err(CoreError::Conflict);
                }
                self.remove_stage(stage)?;
                prior = None;
            }
            let mut file = File::from(
                fs::openat(
                    self.io.directory,
                    &candidate,
                    OFlags::RDWR
                        | OFlags::CREATE
                        | OFlags::NOFOLLOW
                        | OFlags::CLOEXEC
                        | OFlags::NONBLOCK
                        | if prior.is_none() {
                            OFlags::EXCL
                        } else {
                            OFlags::empty()
                        },
                    Mode::RUSR | Mode::WUSR,
                )
                .map_err(|e| self.io.io(e))?,
            );
            let stamp =
                FileEnrollmentJournal::file_metadata(file.metadata().map_err(|e| self.io.io(e))?)?;
            if let Some((_, _, _, previous)) = prior
                && previous.stamp != stamp
            {
                return Err(CoreError::Conflict);
            }
            self.io.named_same(&candidate, &stamp)?;
            file.set_len(0).map_err(|e| self.io.io(e))?;
            file.rewind().map_err(|e| self.io.io(e))?;
            file.write_all(&next.encode()).map_err(|e| self.io.io(e))?;
            file.sync_all().map_err(|e| self.io.io(e))?;
            if self.io.read_file_bounded(&candidate, BYTES)?.bytes != next.encode() {
                return Err(CoreError::Conflict);
            }
            let check = self.scan()?;
            if check
                .get(&id)
                .and_then(|g| g.final_row.as_ref())
                .map(|(r, f)| (r.encode(), &f.stamp))
                != old.map(|(r, f)| (r.encode(), &f.stamp))
            {
                return Err(CoreError::Conflict);
            }
            let mut tail = None;
            let mut action = || {
                let (_, error) = self.io.mutation(EnrollmentNamespace::Rename {
                    from: &candidate,
                    to: &name,
                    create_only: old.is_none(),
                })?;
                tail = error;
                Ok(())
            };
            publish(&mut action)?;
            if let Some(error) = tail {
                return Err(self.io.io(error));
            }
            self.io.sync()?;
            if self.io.read_file_bounded(&name, BYTES)?.bytes != next.encode() {
                return Err(CoreError::Conflict);
            }
            if let Some((_, old)) = old {
                let displaced = self.io.read_file_bounded(&candidate, BYTES)?;
                if displaced.bytes != old.bytes
                    || displaced.stamp.device != old.stamp.device
                    || displaced.stamp.inode != old.stamp.inode
                {
                    return Err(CoreError::Conflict);
                }
                self.remove_stage(&candidate)?;
            }
            Ok(())
        })
    }
}
impl EnrollmentConfigurationStore for FileEnrollmentConfiguration<'_> {
    fn with_non_active_enrollment(
        &self,
        intent: EnrollmentIntent,
        publication: &EnrollmentRetirementPublication<'_>,
    ) -> Result<(), CoreError> {
        self.io.locked(|| {
            let groups = self.scan()?;
            let current = groups.get(&intent.source().bytes()).and_then(|g| g.final_row.as_ref()).map(|(r, _)| *r).ok_or(CoreError::NotFound)?;
            let permitted = match current.phase() {
                vault_application::quick_unlock::EnrollmentConfigurationPhase::Enabled =>
                    current.record() != Some(intent.record()) || current.ownership() != Some(intent.ownership()) || current.credential_version() != intent.credential_version(),
                vault_application::quick_unlock::EnrollmentConfigurationPhase::Disabled => current.credential_version() > intent.credential_version(),
                vault_application::quick_unlock::EnrollmentConfigurationPhase::RevocationPending =>
                    current.credential_version().max(current.pending_version().unwrap_or(0)) > intent.credential_version(),
            };
            if !permitted { return Err(CoreError::Conflict); }
            self.io.sync()?;
            publication.retire()
        })
    }

    fn with_exact_current(
        &self,
        expected: Config,
        publication: &QuickUnlockConfigurationPublication<'_>,
    ) -> Result<vault_application::SessionToken, CoreError> {
        // Acquire the same interprocess lock as config persistence before Core
        // takes host/config/delivery locks. No file IO or KDF enters publish.
        self.io.locked(|| {
            let rows = self.scan()?;
            let current = rows
                .get(&source(expected))
                .and_then(|g| g.final_row.as_ref())
                .map(|(r, _)| *r);
            if current != Some(expected) {
                return Err(CoreError::Conflict);
            }
            self.io.sync()?;
            publication.publish()
        })
    }

    fn load(&self) -> Result<Vec<Config>, CoreError> {
        self.io.locked(|| {
            let rows = self
                .scan()?
                .into_values()
                .filter_map(|g| g.final_row.map(|(r, _)| r))
                .collect();
            // Settle a previous namespace success whose directory-sync ACK was
            // lost before an owner/query treats these rows as durable.
            self.io.sync()?;
            Ok(rows)
        })
    }
    fn persist(
        &self,
        expected: Option<Config>,
        next: Config,
        publication: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError> {
        self.persist_with(expected, next, |op| publication.publish(op))
    }
}
