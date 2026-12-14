//! Temporary synthetic files shared by KeePassXC and Keeva's public Core API.
mod host;
pub mod xml;

pub use host::TempVaultHost;

use keepass::Database;
use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
    process::{Command, ExitStatus, Stdio},
};
use tempfile::TempDir;
use uuid::Uuid;
use zeroize::Zeroizing;

#[derive(Clone, Copy)]
pub struct Vault<'a> {
    pub file: &'a str,
    pub password: &'a str,
    pub key_file: Option<&'a str>,
}

pub struct KeePassXc {
    cli: PathBuf,
    pub(crate) directory: TempDir,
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

    pub(crate) fn path(&self, name: &str) -> PathBuf {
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

    pub fn read_vault(&self, vault: Vault<'_>) -> Database {
        assert!(
            vault.key_file.is_none(),
            "read_vault is for password-only fixtures"
        );
        keeva_core::read(&self.read(vault.file), vault.password).expect("read synthetic vault")
    }

    fn try_run(
        &self,
        operation: &str,
        args: &[&str],
        inputs: &[&str],
    ) -> (bool, Zeroizing<Vec<u8>>, ExitStatus) {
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
        (
            written.is_ok(),
            Zeroizing::new(output.stdout),
            output.status,
        )
    }

    pub fn run(&self, operation: &str, args: &[&str], inputs: &[&str]) -> Zeroizing<Vec<u8>> {
        let (written, stdout, status) = self.try_run(operation, args, inputs);
        assert!(
            written && status.success(),
            "KeePassXC {operation} failed ({status})"
        );
        stdout
    }

    pub fn db_info_status(&self, vault: Vault<'_>) -> Option<i32> {
        let mut args = Vec::new();
        if let Some(key) = vault.key_file {
            args.extend(["-k", key]);
        }
        args.push(vault.file);
        let (written, _, status) = self.try_run("db-info", &args, &[vault.password]);
        assert!(written, "KeePassXC db-info stdin write failed");
        status.code()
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

    /// Group tags require KDBX 4.1, which makes KeePassXC choose 4.1 on import.
    pub fn import_kdbx41(&self, vault: Vault<'_>, metadata: &str, entries: &str) {
        let xml = Zeroizing::new(format!(
            "<KeePassFile><Meta>{metadata}</Meta><Root><Group><Name>Root</Name>\
             <Tags>interop</Tags>{entries}</Group></Root></KeePassFile>"
        ));
        self.import(vault, xml.as_bytes());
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
        self.run(operation, &args, &inputs)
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

    pub fn check_fields(&self, vault: Vault<'_>, entry: &str, expected: &[(&str, &str)]) {
        let keys: Vec<_> = expected.iter().map(|(key, _)| *key).collect();
        let mut lines = Zeroizing::new(String::new());
        for (_, value) in expected {
            lines.push_str(value);
            lines.push('\n');
        }
        assert!(
            self.show(vault, entry, &keys).as_slice() == lines.as_bytes(),
            "KeePassXC field mismatch"
        );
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
