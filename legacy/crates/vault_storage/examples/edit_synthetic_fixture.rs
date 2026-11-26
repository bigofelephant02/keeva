//! Internal independent-client probe; no product entry point or arbitrary credentials.
#[cfg(unix)]
mod unix {
    use std::{
        fs::{self, File, OpenOptions},
        io::{self, Read, Write},
        os::{fd::AsFd, unix::fs::OpenOptionsExt},
        path::Path,
    };
    use vault_application::{
        CoreHost, UnlockCredentials,
        save::{CommitOutcome, SavePhase, SaveTicket},
        storage::{MAX_SNAPSHOT_BYTES, StorageProvider},
    };
    use vault_kdbx::{KdbxCodec, SyntheticEditCodec};
    use vault_storage::{
        fd_fixture::{FdFixtureState, NamespaceFence, NamespaceMutation},
        fixture::FixtureWorkspace,
    };
    struct CoreFence<'a> {
        host: &'a CoreHost,
        ticket: SaveTicket,
    }
    impl NamespaceFence for CoreFence<'_> {
        fn check(&self) -> io::Result<()> {
            self.host
                .save_publication(self.ticket, || ())
                .map_err(|_| io::Error::other("revoked"))
        }
        fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
            self.host
                .save_publication(self.ticket, || mutation.execute())
                .map_err(|_| io::Error::other("revoked"))?
        }
        fn observe_io_error(&self, error: &io::Error) {
            if let Some(errno) = error.raw_os_error() {
                eprintln!("synthetic_storage_errno={errno}");
            }
        }
    }
    struct SeedFence;
    impl NamespaceFence for SeedFence {
        fn check(&self) -> io::Result<()> {
            Ok(())
        }
        fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
            mutation.execute()
        }
    }
    enum ProbeState {
        Fixture(FdFixtureState),
        #[cfg(feature = "authorized-storage")]
        Authorized(vault_storage::authorized::AuthorizedFileState),
    }
    impl ProbeState {
        fn new(root: &File, name: &str, formal: bool) -> Result<Self, Box<dyn std::error::Error>> {
            if formal {
                #[cfg(feature = "authorized-storage")]
                {
                    return Ok(Self::Authorized(
                        vault_storage::authorized::AuthorizedFileState::new(
                            root.as_fd(),
                            name,
                            &SeedFence,
                        )?,
                    ));
                }
                #[cfg(not(feature = "authorized-storage"))]
                {
                    let _ = name;
                    return Err("formal storage not built".into());
                }
            }
            Ok(Self::Fixture(FdFixtureState::new(root.as_fd())?))
        }
        fn bind<'a>(
            &'a self,
            root: &'a File,
            fence: &'a dyn NamespaceFence,
        ) -> Result<Box<dyn StorageProvider + 'a>, Box<dyn std::error::Error>> {
            Ok(match self {
                Self::Fixture(state) => Box::new(state.bind_fenced(root.as_fd(), fence)?),
                #[cfg(feature = "authorized-storage")]
                Self::Authorized(state) => Box::new(state.bind(root.as_fd(), fence)?),
            })
        }
        fn backup(&self, root: &File, name: &str) -> Result<Vec<u8>, Box<dyn std::error::Error>> {
            Ok(match self {
                Self::Fixture(state) => state.bind(root.as_fd())?.backup_bytes(name)?,
                #[cfg(feature = "authorized-storage")]
                Self::Authorized(state) => {
                    state.bind(root.as_fd(), &SeedFence)?.backup_bytes(name)?
                }
            })
        }
    }
    fn bounded(path: &Path, maximum: usize) -> Result<Vec<u8>, Box<dyn std::error::Error>> {
        let file = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
            .open(path)?;
        if !file.metadata()?.is_file() || file.metadata()?.len() > maximum as u64 {
            return Err("fixture input refused".into());
        }
        let mut bytes = Vec::new();
        file.take(maximum as u64 + 1).read_to_end(&mut bytes)?;
        if bytes.len() > maximum {
            return Err("fixture input limit".into());
        }
        Ok(bytes)
    }
    pub fn run() -> Result<(), Box<dyn std::error::Error>> {
        let args: Vec<_> = std::env::args_os().collect();
        if args.len() != 3 && args.len() != 4 {
            return Err("expected synthetic workspace and credential mode".into());
        }
        let recoverable = args.get(3).is_some_and(|v| v == "--recoverable");
        let enospc = args.get(3).is_some_and(|v| v == "--authorized-enospc");
        let recover_enospc = args
            .get(3)
            .is_some_and(|v| v == "--authorized-recover-enospc");
        let with_tags = args
            .get(3)
            .is_some_and(|v| v == "--staged-fields-group-tags");
        let with_totp = args
            .get(3)
            .is_some_and(|v| v == "--staged-fields-group-totp");
        let group_move =
            with_tags || with_totp || args.get(3).is_some_and(|v| v == "--staged-fields-group");
        let authorized_directory = recoverable
            || enospc
            || recover_enospc
            || args.get(3).is_some_and(|v| v == "--authorized-directory");
        let staged_fields = authorized_directory
            || group_move
            || args.get(3).is_some_and(|v| v == "--staged-fields");
        let session_key = staged_fields || args.get(3).is_some_and(|v| v == "--session-key");
        if args.len() == 4 && !session_key {
            return Err("invalid fixture encoder".into());
        }
        let work = Path::new(&args[1]);
        let mode = args[2].to_str().ok_or("invalid fixture mode")?;
        if fs::symlink_metadata(work)?.file_type().is_symlink()
            || bounded(&work.join(".keeplune-interop-fixture"), 32)? != b"synthetic-only-v1\n"
        {
            return Err("synthetic workspace marker required".into());
        }
        if !matches!(mode, "password" | "combo" | "keyfile" | "empty-combo") {
            return Err("invalid fixture mode".into());
        }
        let key = if mode == "password" {
            None
        } else {
            let key = bounded(&work.join("synthetic.keyx"), 32)?;
            if key != [7u8; 32] {
                return Err("unexpected fixture key".into());
            }
            Some(key)
        };
        let credentials = || UnlockCredentials {
            password: match mode {
                "keyfile" => None,
                "empty-combo" => Some(""),
                _ => Some("fixture-only"),
            },
            keyfile: key.as_deref(),
        };
        let original = bounded(&work.join("input.kdbx"), MAX_SNAPSHOT_BYTES)?;
        let workspace = if enospc || recover_enospc {
            None
        } else {
            Some(FixtureWorkspace::create()?)
        };
        let root = File::open(workspace.as_ref().map_or(work, |fixture| fixture.path()))?;
        let name = if enospc || recover_enospc {
            "input.kdbx"
        } else if authorized_directory {
            "合成 密码🌙.kdbx"
        } else {
            "vault.kdbx"
        };
        let state = ProbeState::new(&root, name, authorized_directory)?;
        if recover_enospc {
            #[cfg(feature = "authorized-storage")]
            if let ProbeState::Authorized(state) = &state {
                let outcome = state.bind(root.as_fd(), &SeedFence)?.recover(name)?;
                if outcome != vault_storage::authorized::Recovery::Aborted {
                    return Err("expected an aborted disk-full transaction".into());
                }
                return Ok(());
            }
            return Err("authorized storage not built".into());
        }
        let provider = state.bind(&root, &SeedFence)?;
        if !enospc {
            provider.commit(name, &original, None)?;
        }
        let observed = provider.read_snapshot(name)?;
        #[cfg(feature = "recovery-store")]
        let recovery_workspace = FixtureWorkspace::create()?;
        #[cfg(feature = "recovery-store")]
        let recovery_root = File::open(recovery_workspace.path())?;
        #[cfg(feature = "recovery-store")]
        let recovery_id = vault_application::save::RecoveryId::new([42; 32])?;
        #[cfg(feature = "recovery-store")]
        let recovery_state = vault_storage::recovery::RecoveryFileState::new(
            recovery_root.as_fd(),
            recovery_id,
            &SeedFence,
        )?;
        #[cfg(feature = "recovery-store")]
        let recovery_store = recovery_state.bind(recovery_root.as_fd(), &SeedFence)?;
        let host = CoreHost::default();
        let source = host.source_create()?;
        let ticket = host.source_read_begin(source)?;
        host.source_read_publish(ticket, &observed.bytes)?;
        let codec: &dyn vault_application::VaultCodec = if session_key {
            #[cfg(feature = "local-write")]
            {
                &vault_kdbx::EditableKdbxCodec
            }
            #[cfg(not(feature = "local-write"))]
            {
                return Err("formal session encoder not built".into());
            }
        } else {
            &SyntheticEditCodec
        };
        let token = host.unlock_source(codec, source, credentials())?;
        let binding = host.save_attach(token, &observed)?;
        let page = host.page(token, 0, 100)?;
        let id = page
            .entries
            .iter()
            .find(|summary| {
                host.entry_detail(token, &summary.id)
                    .ok()
                    .and_then(|detail| detail.location)
                    .is_some_and(|location| !location.recycled)
            })
            .ok_or("fixture needs a non-recycled entry")?
            .id
            .clone();
        drop(page);
        let tags = with_tags.then(|| vec!["synthetic-edited".to_string(), "合成".to_string()]);
        let target_group = if group_move {
            Some(
                host.groups(token, 0, 100)?
                    .groups
                    .into_iter()
                    .find(|group| group.parent.is_none())
                    .ok_or("synthetic destination group missing")?
                    .id,
            )
        } else {
            None
        };
        if !staged_fields {
            host.edit_title(token, binding, &id, "SYNTHETIC_EDITED_TITLE")?;
        }
        let plan = if staged_fields {
            #[cfg(feature = "local-write")]
            {
                let mut changes: Vec<_> = [
                    ("Title", "SYNTHETIC_EDITED_TITLE"),
                    ("UserName", "SYNTHETIC_EDITED_USERNAME"),
                    ("Password", "SYNTHETIC_EDITED_PASSWORD"),
                    ("URL", "https://synthetic.invalid/edited"),
                    ("Notes", "合成修改\n第二行"),
                    ("Synthetic edit custom", "SYNTHETIC_EDITED_CUSTOM"),
                ]
                .into_iter()
                .map(|(name, value)| vault_domain::FieldEdit {
                    name: name.into(),
                    value: value.into(),
                    protected: (name == "Synthetic edit custom").then_some(true),
                    remove: false,
                })
                .collect();
                if with_totp {
                    changes.push(vault_domain::FieldEdit {
                        name: "otp".into(),
                        value: "otpauth://totp/Synthetic:edit?secret=JBSWY3DPEHPK3PXP&algorithm=SHA256&digits=8&period=30".into(),
                        protected: Some(true),
                        remove: false,
                    });
                }
                if recoverable {
                    #[cfg(feature = "recovery-store")]
                    {
                        host.edit_prepare_recoverable_in_group(
                            token,
                            binding,
                            &id,
                            &changes,
                            target_group.as_deref(),
                            recovery_id,
                            &recovery_store,
                        )?
                    }
                    #[cfg(not(feature = "recovery-store"))]
                    {
                        return Err("recovery store not built".into());
                    }
                } else if let Some(tags) = &tags {
                    host.edit_prepare_with_tags(
                        token,
                        binding,
                        &id,
                        &changes,
                        target_group.as_deref(),
                        Some(tags),
                    )?
                } else {
                    host.edit_prepare_in_group(
                        token,
                        binding,
                        &id,
                        &changes,
                        target_group.as_deref(),
                    )?
                }
            }
            #[cfg(not(feature = "local-write"))]
            {
                return Err("formal session encoder not built".into());
            }
        } else if session_key {
            #[cfg(feature = "local-write")]
            {
                host.save_prepare_session(token, binding)?
            }
            #[cfg(not(feature = "local-write"))]
            {
                return Err("formal session encoder not built".into());
            }
        } else {
            host.save_prepare(token, binding, credentials())?
        };
        let (host, plan) = if recoverable {
            #[cfg(feature = "recovery-store")]
            {
                let draft = recovery_store.read()?;
                if draft.encrypted() != plan.encrypted() {
                    return Err("recovery candidate mismatch".into());
                }
                host.lock_all()?;
                drop(plan);
                drop(host);
                let fresh_state = vault_storage::recovery::RecoveryFileState::new(
                    recovery_root.as_fd(),
                    recovery_id,
                    &SeedFence,
                )?;
                let recovered = fresh_state
                    .bind(recovery_root.as_fd(), &SeedFence)?
                    .read()?;
                let host = CoreHost::default();
                let source = host.source_create()?;
                let read = host.source_read_begin(source)?;
                host.source_read_publish(read, &original)?;
                let (token, binding) = host.unlock_recovery_source(
                    codec,
                    source,
                    recovery_id,
                    &recovered,
                    &observed,
                    credentials(),
                )?;
                let plan = host.save_prepare_recovery(token, binding, &recovered)?;
                (host, plan)
            }
            #[cfg(not(feature = "recovery-store"))]
            {
                return Err("recovery store not built".into());
            }
        } else {
            (host, plan)
        };
        host.save_begin(plan.ticket)?;
        let fence = CoreFence {
            host: &host,
            ticket: plan.ticket,
        };
        let scoped = state.bind(&root, &fence)?;
        let committed = scoped.commit(name, plan.encrypted(), Some(plan.expected))?;
        let final_snapshot = scoped.read_snapshot(name)?;
        if final_snapshot.version != committed {
            return Err("fixture outcome uncertain".into());
        }
        let result = final_snapshot.bytes.clone();
        if host
            .save_complete(plan.ticket, CommitOutcome::Committed(final_snapshot))?
            .phase
            != SavePhase::Clean
        {
            return Err("fixture save not confirmed".into());
        }
        #[cfg(feature = "recovery-store")]
        if recoverable
            && recovery_store.read()?.disposition(recovery_id, &result)?
                != vault_application::save::RecoveryDisposition::AlreadySaved
        {
            return Err("committed recovery classification mismatch".into());
        }
        if state.backup(&root, name)? != original {
            return Err("fixture backup changed".into());
        }
        // Reopen through the normal read-only bounded codec, not the editor.
        let reopened = CoreHost::default();
        let fresh = reopened.unlock_with_credentials(&KdbxCodec, &result, credentials())?;
        drop(reopened.page(fresh, 0, 1)?);
        reopened.lock(fresh.handle)?;
        let mut output = OpenOptions::new()
            .write(true)
            .create_new(true)
            .custom_flags(libc::O_NOFOLLOW)
            .open(work.join("rust-edited.kdbx"))?;
        output.write_all(&result)?;
        output.sync_all()?;
        #[cfg(feature = "recovery-store")]
        if recoverable {
            let mut envelope = OpenOptions::new()
                .write(true)
                .create_new(true)
                .custom_flags(libc::O_NOFOLLOW)
                .open(work.join("synthetic-recovery.klr"))?;
            envelope.write_all(recovery_store.read()?.encoded())?;
            envelope.sync_all()?;
        }
        if bounded(&work.join("input.kdbx"), MAX_SNAPSHOT_BYTES)? != original {
            return Err("fixture source changed".into());
        }
        Ok(())
    }
}
fn main() {
    #[cfg(not(unix))]
    eprintln!("Synthetic borrowed-FD edit probe requires Unix; no verification performed");
    #[cfg(unix)]
    if let Err(error) = unix::run() {
        eprintln!("Synthetic edit/save probe failed: {error}");
        std::process::exit(1);
    }
    #[cfg(unix)]
    println!(
        "PASS: synthetic Core edit, borrowed-FD atomic save, complete backup and bounded reopen"
    );
}
