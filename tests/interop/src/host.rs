use crate::{KeePassXc, Vault};
use keeva_core::{AccessIntent, AccessPhase, Core, Event, Reply, draft, save, workspace};
use keeva_platform::{
    CreatedFile, Effect, FileError, FileIdentity, FileRead, FileSelection, Outcome, SaveGrant,
    execute_effect,
};
use std::{collections::VecDeque, fs, io::Write, path::Path};
use tempfile::{NamedTempFile, TempDir};
use uuid::Uuid;
use zeroize::Zeroizing;

#[path = "../../../crates/keeva_core/tests/support/fake.rs"]
mod non_file_platform;

/// Local file references and save grants are single filenames inside the CLI fixture.
pub struct TempVaultHost<'a> {
    pub core: Core,
    files: &'a KeePassXc,
    platform: non_file_platform::FakePlatform,
    _data: TempDir,
    operation: u64,
}

impl<'a> TempVaultHost<'a> {
    pub fn new(files: &'a KeePassXc) -> Self {
        let data = tempfile::tempdir().expect("create temporary Core directory");
        let core = Core::new();
        let start = core.start(data.path().into());
        let mut host = Self {
            core,
            files,
            platform: non_file_platform::FakePlatform::default(),
            _data: data,
            operation: 0,
        };
        host.drive(start);
        host
    }

    pub fn drive(&mut self, reply: Reply) -> Vec<Event> {
        self.drive_with_picks(reply, &[])
    }

    fn drive_with_picks(&mut self, reply: Reply, picks: &[&str]) -> Vec<Event> {
        let mut picks = picks.iter().copied();
        let mut queue = VecDeque::from([reply]);
        let mut events = Vec::new();
        while let Some(reply) = queue.pop_front() {
            assert!(reply.http_tasks.is_empty(), "unexpected HTTP task");
            events.extend(reply.events);
            for effect in reply.effects {
                if let Some(outcome) = self.execute(effect, &mut picks) {
                    queue.push_back(self.core.report(outcome, 0));
                }
            }
        }
        assert!(
            picks.next().is_none(),
            "Core did not request a fixture file"
        );
        events
    }

    fn execute<'b>(
        &mut self,
        effect: Effect,
        picks: &mut impl Iterator<Item = &'b str>,
    ) -> Option<Outcome> {
        if let Effect::AtomicReplace { token, .. }
        | Effect::WriteNewFile { token, .. }
        | Effect::KeychainPut { token, .. }
        | Effect::LocalIpcSend { token, .. }
        | Effect::ClipboardWrite { token, .. }
        | Effect::OpenUrl { token, .. } = &effect
        {
            assert!(self.core.claim_effect(*token), "Core revoked an effect");
        }
        Some(match effect {
            Effect::PickOpenFile { token, .. } => {
                let name = picks.next().expect("unexpected open picker");
                assert!(self.files.path(name).is_file(), "missing temporary file");
                Outcome::OpenFilePicked {
                    token,
                    result: Ok(Some(FileSelection {
                        reference: name.into(),
                        display_name: Some(name.into()),
                        directory: None,
                        writable: Some(true),
                    })),
                }
            }
            Effect::PickSaveFile { token, .. } => {
                let name = picks.next().expect("unexpected save picker");
                Outcome::SaveFilePicked {
                    token,
                    result: Ok(Some(SaveGrant {
                        token: name.into(),
                        display_name: Some(name.into()),
                        directory: None,
                        destination_identity: None,
                    })),
                }
            }
            Effect::ReadFile {
                token,
                reference,
                max_bytes,
            } => {
                let path = self.files.path(&reference);
                let result = if path.metadata().expect("stat temporary file").len() > max_bytes {
                    Err(FileError::TooLarge)
                } else {
                    Ok(FileRead {
                        bytes: self.files.read(&reference),
                        identity: Some(identity(&path)),
                        writable: Some(true),
                    })
                };
                Outcome::FileRead { token, result }
            }
            Effect::WriteNewFile {
                token,
                grant,
                bytes,
            } => {
                let path = self.files.path(&grant);
                fs::File::create_new(&path)
                    .expect("create temporary file")
                    .write_all(&bytes)
                    .expect("write new file");
                Outcome::NewFileWritten {
                    token,
                    result: Ok(CreatedFile {
                        reference: grant.clone(),
                        display_name: Some(grant),
                        directory: None,
                        identity: Some(identity(&path)),
                    }),
                }
            }
            Effect::AtomicReplace {
                token,
                reference,
                bytes,
            } => {
                let path = self.files.path(&reference);
                assert!(path.is_file(), "missing replacement target");
                let mut staged =
                    NamedTempFile::new_in(self.files.directory.path()).expect("stage replacement");
                staged.write_all(&bytes).expect("write replacement");
                staged.persist(&path).expect("publish replacement");
                Outcome::FileReplaced {
                    token,
                    result: Ok(Some(identity(&path))),
                }
            }
            other => return execute_effect(&self.platform, other).0,
        })
    }

    pub fn create(&mut self, vault: Vault<'_>) -> String {
        let mut picks: Vec<_> = vault.key_file.into_iter().collect();
        picks.push(vault.file);
        let reply = self
            .core
            .create_vault("Synthetic", vault.password, vault.key_file.is_some());
        assert!(
            self.drive_with_picks(reply, &picks)
                .contains(&Event::Created),
            "Core creation failed"
        );
        self.unlock(vault.password)
    }

    pub fn open(&mut self, vault: Vault<'_>) -> String {
        let reply = self.core.submit_access_at(AccessIntent::OpenFile, 0);
        self.drive_with_picks(reply, &[vault.file]);
        let view = self.core.access_view();
        assert!(view.phase == AccessPhase::Locked, "Core open failed");
        let target = view.target.expect("missing open target");
        assert!(
            target.file_name.as_deref() == Some(vault.file),
            "wrong open target"
        );
        if let Some(key) = vault.key_file {
            let reply = self
                .core
                .submit_access_at(AccessIntent::ChooseKeyFile(target.id), 0);
            self.drive_with_picks(reply, &[key]);
        }
        self.unlock(vault.password)
    }

    pub fn unlock(&mut self, password: &str) -> String {
        let id = self
            .core
            .access_view()
            .target
            .expect("missing locked target")
            .id;
        let reply = self.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new(password.into()),
            },
            0,
        );
        assert!(
            self.drive(reply).contains(&Event::Unlocked),
            "Core unlock failed"
        );
        self.core
            .workspace_start(1)
            .expect("open workspace")
            .session
    }

    pub fn entries(&self, session: &str) -> Vec<workspace::Row> {
        self.core
            .workspace_browse(
                session,
                workspace::Query {
                    scope: &workspace::Scope::All,
                    text: "",
                    order: workspace::Order::Title,
                    descending: false,
                    selected: None,
                },
            )
            .expect("browse entries")
            .entries
    }

    pub fn entry_by_title(&self, session: &str, title: &str) -> workspace::Row {
        self.entries(session)
            .into_iter()
            .find(|row| row.title.as_deref() == Some(title))
            .expect("entry missing from workspace")
    }

    pub fn field(&self, session: &str, entry: &str, field: &str) -> Zeroizing<String> {
        self.core
            .workspace_reveal(session, entry, field, 0)
            .expect("read field")
            .0
    }

    pub fn new_entry(&self, session: &str, template: draft::Template) -> draft::View {
        self.core
            .begin_draft(
                session,
                draft::Target::New {
                    template,
                    group: None,
                },
            )
            .expect("begin new entry draft")
    }

    pub fn edit(&self, session: &str, entry: &str) -> draft::View {
        self.core
            .begin_draft(session, draft::Target::Existing(entry.into()))
            .expect("begin draft")
    }

    pub fn update(&mut self, revision: &draft::Revision, change: draft::Change) -> draft::View {
        self.operation += 1;
        self.core
            .update_draft(revision.session(), revision, self.operation, change)
            .expect("update draft")
    }

    pub fn set_field(
        &mut self,
        revision: &draft::Revision,
        field: &str,
        value: &str,
    ) -> draft::View {
        self.update(
            revision,
            draft::Change::SetValue {
                field: field.into(),
                value: Zeroizing::new(value.into()),
                edit_group: None,
            },
        )
    }

    fn pick_attachment(
        &mut self,
        revision: &draft::Revision,
        name: &str,
        data: &[u8],
    ) -> Vec<Event> {
        self.files.write(name, data);
        self.operation += 1;
        let reply = self
            .core
            .pick_draft_attachment(revision.session(), revision, self.operation)
            .expect("pick attachment");
        self.drive_with_picks(reply, &[name])
    }

    fn accepted_attachment(events: Vec<Event>) -> draft::View {
        events
            .into_iter()
            .find_map(|event| match event {
                Event::AttachmentPicker(draft::AttachmentPickerStatus::Accepted(view)) => {
                    Some(*view)
                }
                _ => None,
            })
            .expect("accept attachment")
    }

    pub fn add_attachment(
        &mut self,
        revision: &draft::Revision,
        name: &str,
        data: &[u8],
    ) -> draft::View {
        let events = self.pick_attachment(revision, name, data);
        Self::accepted_attachment(events)
    }

    pub fn replace_attachment(
        &mut self,
        revision: &draft::Revision,
        name: &str,
        data: &[u8],
    ) -> draft::View {
        let token =
            self.pick_attachment(revision, name, data)
                .into_iter()
                .find_map(|event| match event {
                    Event::AttachmentPicker(
                        draft::AttachmentPickerStatus::ConfirmReplacement { token, .. },
                    ) => Some(token),
                    _ => None,
                })
                .expect("missing replacement confirmation");
        let confirmed = self.core.decide_draft_attachment(token, true);
        let events = self.drive(confirmed);
        Self::accepted_attachment(events)
    }

    pub fn attachment(
        &mut self,
        session: &str,
        entry: &str,
        version: Option<&str>,
        id: &str,
    ) -> Zeroizing<Vec<u8>> {
        let name = Uuid::new_v4().to_string();
        let reply = self
            .core
            .workspace_export_attachment(session, entry, version, id)
            .expect("export attachment");
        assert!(
            self.drive_with_picks(reply, &[&name])
                .contains(&Event::AttachmentExported),
            "Core attachment export failed"
        );
        self.files.read(&name)
    }

    pub fn save(&mut self, revision: &draft::Revision) -> String {
        let reply = self
            .core
            .request_draft_save(revision.session(), revision)
            .expect("request draft save");
        self.drive(reply)
            .into_iter()
            .find_map(|event| match event {
                Event::Save(save::Event::Saved { entry, .. }) => Some(entry),
                _ => None,
            })
            .expect("Core did not verify the saved draft")
    }

    pub fn lock(&mut self) {
        self.drive(self.core.lock());
        assert!(
            self.core.access_view().phase == AccessPhase::Locked,
            "Core lock failed"
        );
    }
}

fn identity(path: &Path) -> FileIdentity {
    let metadata = path.metadata().expect("stat temporary file");
    #[cfg(unix)]
    let value = {
        use std::os::unix::fs::MetadataExt;
        format!("{}:{}", metadata.dev(), metadata.ino())
    };
    #[cfg(not(unix))]
    let value = {
        let modified = metadata
            .modified()
            .ok()
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        format!("{}:{}:{}", path.display(), metadata.len(), modified)
    };
    FileIdentity {
        scope: "interop".into(),
        value,
    }
}
