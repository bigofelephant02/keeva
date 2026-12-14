//! Temporary synthetic files shared by KeePassXC and Keeva's public Core API.
use keeva_core::{AccessIntent, AccessPhase, Core, Event, Reply, draft, save, workspace};
use keeva_platform::{
    CreatedFile, Effect, FileError, FileIdentity, FileRead, FileSelection, Outcome, SaveGrant,
    execute_effect,
};
use std::{
    collections::VecDeque,
    fs,
    io::Write,
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    process::{Command, Stdio},
};
use tempfile::{NamedTempFile, TempDir};
use uuid::Uuid;
use zeroize::Zeroizing;

// Reuse the in-memory platform for non-file effects such as the startup keychain sweep.
#[path = "../../../crates/keeva_core/tests/support/fake.rs"]
mod fake;

#[derive(Clone, Copy)]
pub struct Vault<'a> {
    pub file: &'a str,
    pub password: &'a str,
    pub key_file: Option<&'a str>,
}

pub struct KeePassXc {
    cli: PathBuf,
    directory: TempDir,
}

impl KeePassXc {
    pub fn require() -> Self {
        let cli = std::env::var_os("KEEVA_KEEPASSXC_CLI")
            .filter(|value| !value.to_string_lossy().trim().is_empty())
            .and_then(|value| fs::canonicalize(value).ok())
            .filter(|path| path.is_file())
            .expect("KEEVA_KEEPASSXC_CLI must point to keepassxc-cli");
        let directory = tempfile::tempdir().expect("create temporary interop directory");
        let version = Command::new(&cli)
            .current_dir(directory.path())
            .arg("--version")
            .output();
        assert!(
            version.is_ok_and(|output| output.status.success()),
            "keepassxc-cli --version failed"
        );
        Self { cli, directory }
    }

    fn path(&self, name: &str) -> PathBuf {
        assert!(
            Path::new(name).file_name() == Some(name.as_ref()),
            "expected a fixture filename"
        );
        self.directory.path().join(name)
    }

    pub fn write(&self, name: &str, data: &[u8]) {
        fs::write(self.path(name), data).expect("write temporary fixture");
    }

    pub fn read(&self, name: &str) -> Zeroizing<Vec<u8>> {
        Zeroizing::new(fs::read(self.path(name)).expect("read temporary fixture"))
    }

    pub fn run(&self, operation: &str, args: &[&str], inputs: &[&str]) -> Vec<u8> {
        let mut child = Command::new(&self.cli)
            .current_dir(self.directory.path())
            .args([operation, "-q"])
            .args(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap_or_else(|_| panic!("KeePassXC {operation} failed to start"));
        let mut stdin = child.stdin.take().expect("piped stdin");
        let written = inputs
            .iter()
            .try_for_each(|input| writeln!(stdin, "{input}"));
        drop(stdin);
        let output = child
            .wait_with_output()
            .unwrap_or_else(|_| panic!("KeePassXC {operation} failed"));
        assert!(
            written.is_ok() && output.status.success(),
            "KeePassXC {operation} failed ({})",
            output.status
        );
        output.stdout
    }

    pub fn import(&self, vault: Vault<'_>, xml: &[u8]) {
        let source = format!("{}.xml", Uuid::new_v4());
        self.write(&source, xml);
        let mut args = vec!["-p", "-t", "100"];
        if let Some(key) = vault.key_file {
            args.extend(["--set-key-file", key]);
        }
        args.extend([&source, vault.file]);
        self.run("import", &args, &[vault.password, vault.password]);
    }

    fn command(
        &self,
        vault: Vault<'_>,
        operation: &str,
        options: &[&str],
        positional: &[&str],
        password: Option<&str>,
    ) -> Zeroizing<Vec<u8>> {
        let mut args = options.to_vec();
        if let Some(key) = vault.key_file {
            args.extend(["-k", key]);
        }
        let mut inputs = vec![vault.password];
        if let Some(password) = password {
            args.push("-p");
            inputs.push(password);
        }
        args.push(vault.file);
        args.extend_from_slice(positional);
        Zeroizing::new(self.run(operation, &args, &inputs))
    }

    pub fn export(&self, vault: Vault<'_>) -> Zeroizing<Vec<u8>> {
        self.command(vault, "export", &["-f", "xml"], &[], None)
    }

    pub fn add(&self, vault: Vault<'_>, entry: &str, options: &[&str], password: Option<&str>) {
        self.command(vault, "add", options, &[entry], password);
    }

    pub fn edit(&self, vault: Vault<'_>, entry: &str, options: &[&str], password: Option<&str>) {
        self.command(vault, "edit", options, &[entry], password);
    }

    pub fn show(&self, vault: Vault<'_>, entry: &str, fields: &[&str]) -> Zeroizing<Vec<u8>> {
        let mut options = vec!["-s"];
        for field in fields {
            options.extend(["-a", field]);
        }
        self.command(vault, "show", &options, &[entry], None)
    }

    pub fn show_totp(&self, vault: Vault<'_>, entry: &str) -> Zeroizing<Vec<u8>> {
        self.command(vault, "show", &["--totp"], &[entry], None)
    }

    pub fn attachment_import(&self, vault: Vault<'_>, entry: &str, name: &str, data: &[u8]) {
        let source = Uuid::new_v4().to_string();
        self.write(&source, data);
        self.command(
            vault,
            "attachment-import",
            &[],
            &[entry, name, &source],
            None,
        );
    }

    pub fn attachment_export(
        &self,
        vault: Vault<'_>,
        entry: &str,
        name: &str,
    ) -> Zeroizing<Vec<u8>> {
        let output = Uuid::new_v4().to_string();
        self.command(
            vault,
            "attachment-export",
            &[],
            &[entry, name, &output],
            None,
        );
        self.read(&output)
    }

    pub fn check_attachment(&self, vault: Vault<'_>, entry: &str, name: &str, expected: &[u8]) {
        assert!(
            self.attachment_export(vault, entry, name).as_slice() == expected,
            "KeePassXC attachment bytes differ"
        );
    }
}

/// Local file references and save grants are single filenames inside the CLI fixture.
pub struct TempVaultHost<'a> {
    pub core: Core,
    files: &'a KeePassXc,
    platform: fake::FakePlatform,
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
            platform: fake::FakePlatform::default(),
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
            other => return execute_effect(&mut self.platform, other).0,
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

    pub fn field(&self, session: &str, entry: &str, field: &str) -> Zeroizing<String> {
        self.core
            .workspace_reveal(session, entry, field, 0)
            .expect("read field")
            .0
    }

    pub fn edit(&self, session: &str, entry: &str) -> draft::View {
        self.core
            .begin_draft(session, draft::Target::Existing(entry.into()))
            .expect("begin draft")
    }

    pub fn set_field(
        &mut self,
        revision: &draft::Revision,
        field: &str,
        value: &str,
    ) -> draft::View {
        self.operation += 1;
        self.core
            .update_draft(
                revision.session(),
                revision,
                self.operation,
                draft::Change::SetValue {
                    field: field.into(),
                    value: Zeroizing::new(value.into()),
                    edit_group: None,
                },
            )
            .expect("edit draft field")
    }

    pub fn add_attachment(
        &mut self,
        revision: &draft::Revision,
        name: &str,
        data: &[u8],
    ) -> draft::View {
        self.files.write(name, data);
        self.operation += 1;
        let reply = self
            .core
            .pick_draft_attachment(revision.session(), revision, self.operation)
            .expect("pick attachment");
        self.drive_with_picks(reply, &[name])
            .into_iter()
            .find_map(|event| match event {
                Event::AttachmentPicker(draft::AttachmentPickerStatus::Accepted(view)) => {
                    Some(*view)
                }
                _ => None,
            })
            .expect("accept attachment")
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
    FileIdentity {
        scope: "interop".into(),
        value: format!("{}:{}", metadata.dev(), metadata.ino()),
    }
}
