//! Real process termination at local transaction stages; synthetic KDBX input only.
#[cfg(unix)]
struct HarnessProvider {
    #[cfg(feature = "authorized-storage")]
    authorized: Option<(
        std::fs::File,
        vault_storage::authorized::AuthorizedFileState,
    )>,
    path: Option<vault_storage::fixture::LocalFixtureProvider>,
    fd: Option<(std::fs::File, vault_storage::fd_fixture::FdFixtureState)>,
}
#[cfg(all(unix, feature = "authorized-storage"))]
struct SyntheticFence;
#[cfg(all(unix, feature = "authorized-storage"))]
impl vault_storage::authorized::NamespaceFence for SyntheticFence {
    fn check(&self) -> std::io::Result<()> {
        Ok(())
    }
    fn publish(
        &self,
        mutation: vault_storage::authorized::NamespaceMutation<'_>,
    ) -> std::io::Result<()> {
        mutation.execute()
    }
}
#[cfg(unix)]
fn target_name(backend: &str) -> &str {
    if backend == "authorized" {
        "合成 密码🌙.kdbx"
    } else {
        "vault.kdbx"
    }
}
#[cfg(unix)]
impl HarnessProvider {
    fn open(
        path: &std::path::Path,
        backend: &str,
    ) -> Result<Self, vault_application::storage::StorageError> {
        use std::os::fd::AsFd;
        #[cfg(feature = "authorized-storage")]
        if backend == "authorized" {
            let file = std::fs::File::open(path)
                .map_err(|_| vault_application::storage::StorageError::Unavailable)?;
            let state = vault_storage::authorized::AuthorizedFileState::new(
                file.as_fd(),
                target_name(backend),
                &SyntheticFence,
            )?;
            return Ok(Self {
                authorized: Some((file, state)),
                path: None,
                fd: None,
            });
        }
        if backend == "fd" {
            let file = std::fs::File::open(path)
                .map_err(|_| vault_application::storage::StorageError::Unavailable)?;
            let state = vault_storage::fd_fixture::FdFixtureState::new(file.as_fd())?;
            Ok(Self {
                #[cfg(feature = "authorized-storage")]
                authorized: None,
                path: None,
                fd: Some((file, state)),
            })
        } else {
            Ok(Self {
                #[cfg(feature = "authorized-storage")]
                authorized: None,
                path: Some(vault_storage::fixture::LocalFixtureProvider::open_fixture(
                    path,
                )?),
                fd: None,
            })
        }
    }
    fn with<T>(
        &self,
        body: impl FnOnce(&dyn vault_application::storage::StorageProvider) -> T,
    ) -> T {
        use std::os::fd::AsFd;
        #[cfg(feature = "authorized-storage")]
        if let Some((file, state)) = &self.authorized {
            return body(&state.bind(file.as_fd(), &SyntheticFence).unwrap());
        }
        if let Some(path) = &self.path {
            body(path)
        } else {
            let (file, state) = self.fd.as_ref().unwrap();
            body(&state.bind(file.as_fd()).unwrap())
        }
    }
    fn recover(
        &self,
        name: &str,
    ) -> Result<vault_storage::fixture::Recovery, vault_application::storage::StorageError> {
        use std::os::fd::AsFd;
        #[cfg(feature = "authorized-storage")]
        if let Some((file, state)) = &self.authorized {
            return state.bind(file.as_fd(), &SyntheticFence)?.recover(name);
        }
        if let Some(path) = &self.path {
            path.recover(name)
        } else {
            let (file, state) = self.fd.as_ref().unwrap();
            state.bind(file.as_fd())?.recover(name)
        }
    }
    fn backup_bytes(
        &self,
        name: &str,
    ) -> Result<Vec<u8>, vault_application::storage::StorageError> {
        use std::os::fd::AsFd;
        #[cfg(feature = "authorized-storage")]
        if let Some((file, state)) = &self.authorized {
            return state
                .bind(file.as_fd(), &SyntheticFence)?
                .backup_bytes(name);
        }
        if let Some(path) = &self.path {
            path.backup_bytes(name)
        } else {
            let (file, state) = self.fd.as_ref().unwrap();
            state.bind(file.as_fd())?.backup_bytes(name)
        }
    }
    fn commit_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<vault_application::storage::StorageVersion>,
        hook: impl FnMut(vault_storage::fixture::Stage) -> std::io::Result<()>,
    ) -> Result<vault_application::storage::StorageVersion, vault_application::storage::StorageError>
    {
        use std::os::fd::AsFd;
        #[cfg(feature = "authorized-storage")]
        if let Some((file, state)) = &self.authorized {
            return state
                .bind(file.as_fd(), &SyntheticFence)?
                .commit_with_hook(name, bytes, expected, hook);
        }
        if let Some(path) = &self.path {
            path.commit_with_hook(name, bytes, expected, hook)
        } else {
            let (file, state) = self.fd.as_ref().unwrap();
            state
                .bind(file.as_fd())?
                .commit_with_hook(name, bytes, expected, hook)
        }
    }
}

#[cfg(unix)]
fn run() -> Result<(), Box<dyn std::error::Error>> {
    use std::{
        io::{BufRead, BufReader, Write},
        os::unix::process::ExitStatusExt,
        process::{Command, Stdio},
        sync::mpsc,
        time::Duration,
    };
    use vault_application::{CoreHost, storage::StorageError};
    use vault_kdbx::KdbxCodec;
    use vault_storage::fixture::{FixtureWorkspace, Stage};
    const STAGES: [Stage; 8] = [
        Stage::PartialTemp,
        Stage::TempSynced,
        Stage::BackupSynced,
        Stage::IntentSynced,
        Stage::BeforePublish,
        Stage::Published,
        Stage::DirectorySynced,
        Stage::Cleaned,
    ];
    let args: Vec<_> = std::env::args_os().collect();
    if args.get(1).is_some_and(|arg| arg == "child") {
        if args.len() != 7 {
            return Err("invalid child arguments".into());
        }
        let stage: usize = args[3].to_str().ok_or("invalid stage")?.parse()?;
        let provider = HarnessProvider::open(
            std::path::Path::new(&args[2]),
            args[6].to_str().ok_or("invalid backend")?,
        )?;
        let name = target_name(args[6].to_str().ok_or("invalid backend")?);
        let expected = if args[5] == "replace" {
            Some(provider.with(|p| p.read_snapshot(name))?.version)
        } else {
            None
        };
        let new = std::fs::read(&args[4])?;
        provider.commit_with_hook(name, &new, expected, |current| {
            if Some(&current) == STAGES.get(stage) {
                println!("READY");
                std::io::stdout().flush()?;
                loop {
                    std::thread::park();
                }
            }
            Ok(())
        })?;
        return Err("child did not reach requested transaction stage".into());
    }
    let envelope = args.get(1).is_some_and(|v| v == "--recovery-envelope");
    let offset = usize::from(envelope);
    if args.len() != 3 + offset || (envelope && !cfg!(feature = "recovery-store")) {
        return Err("expected two synthetic payload paths".into());
    }
    let old = std::fs::read(&args[1 + offset])?;
    let new = std::fs::read(&args[2 + offset])?;
    if old == new {
        return Err("fixtures must have distinct encrypted bytes".into());
    }
    let backends = if cfg!(feature = "authorized-storage") {
        &["path", "fd", "authorized"][..]
    } else {
        &["path", "fd"][..]
    };
    for backend in backends {
        let name = target_name(backend);
        for operation in ["create", "replace"] {
            for (index, _) in STAGES.iter().enumerate() {
                let workspace = FixtureWorkspace::create()?;
                if *backend == "authorized" {
                    use std::os::unix::fs::PermissionsExt;
                    std::fs::set_permissions(
                        workspace.path(),
                        std::fs::Permissions::from_mode(0o755),
                    )?;
                }
                let provider = HarnessProvider::open(workspace.path(), backend)?;
                if operation == "replace" {
                    provider.with(|p| p.commit(name, &old, None))?;
                }
                let mut child = Command::new(std::env::current_exe()?)
                    .arg("child")
                    .arg(workspace.path())
                    .arg(index.to_string())
                    .arg(&args[2 + offset])
                    .arg(operation)
                    .arg(backend)
                    .stdout(Stdio::piped())
                    .spawn()?;
                let output = child.stdout.take().ok_or("missing child pipe")?;
                let (sender, receiver) = mpsc::channel();
                let reader = std::thread::spawn(move || {
                    let mut line = String::new();
                    let result =
                        BufReader::new(output).read_line(&mut line).is_ok() && line == "READY\n";
                    let _ = sender.send(result);
                });
                let ready = receiver
                    .recv_timeout(Duration::from_secs(10))
                    .unwrap_or(false);
                let excluded =
                    provider.with(|p| p.read_snapshot(name)).err() == Some(StorageError::Conflict);
                let _ = child.kill(); // Unix SIGKILL: no Rust destructors or transaction cleanup.
                let status = child.wait()?;
                reader.join().map_err(|_| "child observation failed")?;
                if !ready || !excluded || status.signal() != Some(9) {
                    return Err("crash fixture did not stop at requested stage".into());
                }
                let restarted = HarnessProvider::open(workspace.path(), backend)?;
                restarted.recover(name)?;
                let snapshot = restarted.with(|p| p.read_snapshot(name));
                if operation == "create" && index < 5 {
                    if snapshot.err() != Some(StorageError::NotFound) {
                        return Err("unpublished create became visible".into());
                    }
                    continue;
                }
                let recovered = snapshot?;
                let expected = if index >= 5 { &new } else { &old };
                if &recovered.bytes != expected {
                    return Err("recovery produced incorrect encrypted bytes".into());
                }
                let host = CoreHost::default();
                #[cfg(feature = "recovery-store")]
                let blob = if envelope {
                    Some(
                        restarted
                            .with(|p| vault_application::save::RecoveryBlob::read(p, name))?
                            .0,
                    )
                } else {
                    None
                };
                #[cfg(feature = "recovery-store")]
                let ciphertext = blob
                    .as_ref()
                    .map_or(recovered.bytes.as_slice(), |b| b.encrypted());
                #[cfg(not(feature = "recovery-store"))]
                let ciphertext = recovered.bytes.as_slice();
                let token = host.unlock(&KdbxCodec, ciphertext, "fixture-only")?;
                let page = host.page(token, 0, 1)?;
                drop(page);
                host.lock(token.handle)?;
                host.close(token.handle)?;
                if operation == "replace" && index >= 2 && restarted.backup_bytes(name)? != old {
                    return Err("complete old backup was not retained".into());
                }
            }
        }
    }
    println!(
        "PASS: {} SIGKILL points ({} adapters × create/replace), process exclusion, recovery, complete encrypted KDBX or unpublished absence",
        backends.len() * 16,
        backends.len()
    );
    Ok(())
}

fn main() {
    #[cfg(unix)]
    if run().is_err() {
        eprintln!("Synthetic storage fault harness failed");
        std::process::exit(1);
    }
    #[cfg(not(unix))]
    eprintln!("Local transaction prototype requires Unix; no verification performed");
}
