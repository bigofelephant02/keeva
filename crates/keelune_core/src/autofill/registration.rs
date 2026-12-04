//! Owns Chrome's registration intent and serializes changes to its manifest.
use super::{AutofillIssue, MANIFEST_FILENAME, host_manifest};
use crate::storage::write_json;
use keelune_platform::{Effect, FileError, Outcome, Token};
use serde::{Deserialize, Serialize};
use std::{
    fs, io,
    path::{Path, PathBuf},
};

const SETTINGS: &str = "chrome-registration.json";
const DIRECTORY: &str = "~/Library/Application Support/Google/Chrome/NativeMessagingHosts/";
const HELPER: &str = "KeeluneNativeMessagingHost";
const ENDPOINT: &str = "ipc.sock";

#[derive(Default, Serialize, Deserialize)]
struct Stored {
    enabled: bool,
    directory: Option<String>,
    // Recorded before a claimed write so that a crash never loses its cleanup obligation.
    manifest_may_exist: bool,
    revoking: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Operation {
    Pick,
    Resolve,
    Write,
    Listen,
    Stop,
    Delete,
}

struct Pending {
    operation: Operation,
    token: Token,
    obsolete: bool,
    claimed: bool,
    previous_manifest: bool,
}

#[derive(Default, PartialEq, Eq)]
enum Listener {
    #[default]
    Off,
    On,
    NeedsStop,
}

pub(crate) struct Registration {
    path: PathBuf,
    stored: Stored,
    pending: Option<Pending>,
    listener: Listener,
    manifest_ready: bool,
    shutdown: bool,
    issue: Option<AutofillIssue>,
    dirty: bool,
}

impl Registration {
    pub(crate) fn new(dir: &Path) -> Self {
        let path = dir.join(SETTINGS);
        let loaded = match fs::read(&path) {
            Ok(data) => serde_json::from_slice(&data).map_err(|_| FileError::Io),
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(Stored::default()),
            Err(_) => Err(FileError::Io),
        };
        let issue = loaded.as_ref().err().copied().map(AutofillIssue::Directory);
        Self {
            path,
            stored: loaded.unwrap_or_default(),
            pending: None,
            listener: Listener::Off,
            manifest_ready: false,
            shutdown: false,
            issue,
            dirty: false,
        }
    }

    pub(crate) fn enabled(&self) -> bool {
        self.stored.enabled && !self.stored.revoking
    }
    pub(crate) fn authorized(&self) -> bool {
        self.stored.directory.is_some() && !self.stored.revoking
    }
    pub(crate) fn busy(&self) -> bool {
        self.pending.is_some()
    }
    pub(crate) fn issue(&self) -> Option<AutofillIssue> {
        self.issue
    }
    pub(crate) fn accepts_ipc(&self) -> bool {
        self.enabled()
            && !self.shutdown
            && self.manifest_ready
            && self.listener == Listener::On
            && self.issue.is_none()
    }

    pub(crate) fn start(&mut self, token: Token) -> Vec<Effect> {
        self.drive(token)
    }

    pub(crate) fn set_enabled(&mut self, enabled: bool, token: Token) -> Vec<Effect> {
        if self.shutdown || (enabled && self.stored.revoking) {
            return vec![];
        }
        self.issue = None;
        if !enabled {
            self.invalidate();
        }
        if self.stored.enabled != enabled || self.dirty {
            self.stored.enabled = enabled;
            self.save();
        }
        self.drive(token)
    }

    pub(crate) fn authorize(&mut self, token: Token) -> Vec<Effect> {
        if self.shutdown || self.busy() || self.stored.revoking {
            return vec![];
        }
        self.issue = None;
        if self.authorized() {
            return self.drive(token);
        }
        self.begin(
            Operation::Pick,
            token,
            Effect::PickDirectory {
                token,
                suggested_path: DIRECTORY.into(),
            },
        )
    }

    pub(crate) fn revoke_directory(&mut self, token: Token) -> Vec<Effect> {
        if self.shutdown {
            return vec![];
        }
        self.invalidate();
        self.issue = None;
        if self.stored.enabled || self.stored.directory.is_some() || self.dirty {
            self.stored.enabled = false;
            self.stored.revoking = self.stored.directory.is_some();
            self.save();
        }
        self.drive(token)
    }

    pub(crate) fn shutdown(&mut self, token: Token) -> Vec<Effect> {
        self.shutdown = true;
        self.invalidate();
        self.drive(token)
    }

    fn invalidate(&mut self) {
        self.manifest_ready = false;
        if self.listener == Listener::On {
            self.listener = Listener::NeedsStop;
        }
        if let Some(pending) = &mut self.pending {
            pending.obsolete = true;
            if pending.operation == Operation::Write && !pending.claimed {
                self.pending = None;
            }
        }
    }

    fn save(&mut self) -> bool {
        self.dirty = write_json(&self.path, &self.stored).is_err();
        if self.dirty {
            self.issue = Some(AutofillIssue::Directory(FileError::Io));
        }
        !self.dirty
    }

    fn begin(&mut self, operation: Operation, token: Token, effect: Effect) -> Vec<Effect> {
        self.pending = Some(Pending {
            operation,
            token,
            obsolete: false,
            claimed: false,
            previous_manifest: self.stored.manifest_may_exist,
        });
        vec![effect]
    }

    pub(crate) fn claim_write(&mut self, token: Token) -> Option<bool> {
        let pending = self.pending.as_mut()?;
        if pending.operation != Operation::Write || pending.token != token {
            return None;
        }
        if pending.claimed || pending.obsolete {
            return Some(false);
        }
        pending.claimed = true;
        if !self.stored.manifest_may_exist {
            self.stored.manifest_may_exist = true;
            if !self.save() {
                self.pending = None;
                self.stored.manifest_may_exist = false;
                return Some(false);
            }
        }
        Some(true)
    }

    fn drive(&mut self, token: Token) -> Vec<Effect> {
        if self.busy() {
            return vec![];
        }
        if self.listener == Listener::NeedsStop {
            return self.begin(
                Operation::Stop,
                token,
                Effect::LocalIpcStop {
                    token,
                    endpoint: ENDPOINT.into(),
                },
            );
        }
        if self.issue.is_some() {
            return vec![];
        }
        if self.dirty && !self.save() {
            return vec![];
        }
        let Some(dir_ref) = self.stored.directory.clone() else {
            return vec![];
        };
        if !self.enabled() {
            if self.stored.manifest_may_exist {
                return self.begin(
                    Operation::Delete,
                    token,
                    Effect::DeleteDirectoryFile {
                        token,
                        dir_ref,
                        file_name: MANIFEST_FILENAME.into(),
                    },
                );
            }
            if self.stored.revoking {
                self.stored.directory = None;
                self.stored.revoking = false;
                if self.save() {
                    return vec![Effect::ReleaseReference { reference: dir_ref }];
                }
                self.stored.directory = Some(dir_ref);
                self.stored.revoking = true;
            }
            return vec![];
        }
        if self.shutdown {
            return vec![];
        }
        if !self.manifest_ready {
            return self.begin(
                Operation::Resolve,
                token,
                Effect::BundleExecutablePath {
                    token,
                    name: HELPER.into(),
                },
            );
        }
        if self.listener == Listener::Off {
            return self.begin(
                Operation::Listen,
                token,
                Effect::LocalIpcListen {
                    token,
                    endpoint: ENDPOINT.into(),
                },
            );
        }
        vec![]
    }

    fn take(&mut self, operation: Operation, token: Token) -> Option<Pending> {
        self.pending
            .take_if(|p| p.operation == operation && p.token == token)
    }

    pub(crate) fn outcome(&mut self, outcome: &Outcome, next: Token) -> Vec<Effect> {
        match outcome {
            Outcome::DirectoryPicked { token, result } => {
                let Some(pending) = self.take(Operation::Pick, *token) else {
                    return vec![];
                };
                let mut effects = vec![];
                match result {
                    Ok(Some(reference)) if !reference.is_empty() => {
                        if !pending.obsolete {
                            self.stored.directory = Some(reference.clone());
                            if !self.save() {
                                self.stored.directory = None;
                            }
                        }
                        if self.stored.directory.is_none() {
                            effects.push(Effect::ReleaseReference {
                                reference: reference.clone(),
                            });
                        }
                    }
                    Ok(Some(_)) if !pending.obsolete => {
                        self.issue = Some(AutofillIssue::Directory(FileError::InvalidReference))
                    }
                    Err(error) if !pending.obsolete => {
                        self.issue = Some(AutofillIssue::Directory(*error))
                    }
                    _ => (),
                }
                effects.extend(self.drive(next));
                return effects;
            }
            Outcome::BundleExecutablePathResolved { token, result } => {
                let Some(pending) = self.take(Operation::Resolve, *token) else {
                    return vec![];
                };
                if !pending.obsolete {
                    let manifest = result.as_ref().map_err(|e| *e).and_then(|path| {
                        host_manifest(Path::new(path)).ok_or(FileError::InvalidReference)
                    });
                    match manifest {
                        Ok(bytes) => {
                            if let Some(dir_ref) = self.stored.directory.clone() {
                                return self.begin(
                                    Operation::Write,
                                    next,
                                    Effect::WriteDirectoryFile {
                                        token: next,
                                        dir_ref,
                                        file_name: MANIFEST_FILENAME.into(),
                                        bytes: bytes.into(),
                                    },
                                );
                            }
                        }
                        Err(error) => self.issue = Some(AutofillIssue::Directory(error)),
                    }
                }
            }
            Outcome::DirectoryFileWritten { token, result } => {
                let Some(pending) = self.take(Operation::Write, *token) else {
                    return vec![];
                };
                self.manifest_ready = pending.claimed && result.is_ok() && !pending.obsolete;
                if let Err(error) = result {
                    if pending.claimed
                        && !pending.previous_manifest
                        && *error != FileError::OutcomeUncertain
                    {
                        self.stored.manifest_may_exist = false;
                        self.save();
                    }
                    if !pending.obsolete {
                        self.issue = Some(AutofillIssue::Directory(*error));
                    }
                } else if !pending.claimed {
                    self.issue = Some(AutofillIssue::Directory(FileError::PermissionDenied));
                }
            }
            Outcome::LocalIpcListening { token, result } => {
                let Some(pending) = self.take(Operation::Listen, *token) else {
                    return vec![];
                };
                match result {
                    Ok(()) => {
                        self.listener = if pending.obsolete {
                            Listener::NeedsStop
                        } else {
                            Listener::On
                        }
                    }
                    Err(_) if !pending.obsolete => self.issue = Some(AutofillIssue::Connection),
                    _ => (),
                }
            }
            Outcome::LocalIpcStopped { token, result } => {
                if self.take(Operation::Stop, *token).is_none() {
                    return vec![];
                }
                match result {
                    Ok(()) | Err(FileError::NotFound) => self.listener = Listener::Off,
                    Err(_) => {
                        self.issue = Some(AutofillIssue::Connection);
                        return vec![];
                    }
                }
            }
            Outcome::DirectoryFileDeleted { token, result } => {
                if self.take(Operation::Delete, *token).is_none() {
                    return vec![];
                }
                match result {
                    Ok(()) | Err(FileError::NotFound) => {
                        self.stored.manifest_may_exist = false;
                        self.manifest_ready = false;
                        self.save();
                    }
                    Err(error) => self.issue = Some(AutofillIssue::Directory(*error)),
                }
            }
            _ => return vec![],
        }
        self.drive(next)
    }
}

#[cfg(test)]
mod tests;
