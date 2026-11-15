//! Persistent, cross-platform recent-vault metadata. Host references stay opaque.
use crate::api::{BridgeReadError as Error, BridgeRecentVault as Entry};
use std::{
    collections::HashSet,
    fs::{File, OpenOptions},
    io::{ErrorKind, Read, Write},
    path::Path,
};

const LIMIT: usize = 20;
const MAX_BYTES: u64 = 4 * 1024 * 1024;
const INDEX: &str = "recent-vaults-v1.json";

pub(crate) fn private_options() -> OpenOptions {
    let mut options = OpenOptions::new();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
        options.custom_flags(FILE_FLAG_OPEN_REPARSE_POINT);
    }
    options
}

pub(crate) fn require_private_file(file: &File) -> Result<(), Error> {
    let metadata = file.metadata().map_err(|_| Error::Internal)?;
    if !metadata.is_file() {
        return Err(Error::InvalidDatabase);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        if metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(Error::InvalidDatabase);
        }
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if metadata.uid() != unsafe { libc::geteuid() }
            || metadata.nlink() != 1
            || metadata.mode() & 0o7777 != 0o600
        {
            return Err(Error::InvalidDatabase);
        }
    }
    Ok(())
}

pub(crate) fn lock(directory: &Path, lock_name: &str) -> Result<File, Error> {
    if !directory.is_absolute() {
        return Err(Error::InvalidArgument);
    }
    let metadata = directory.symlink_metadata().map_err(|_| Error::InvalidArgument)?;
    if !metadata.is_dir() {
        return Err(Error::InvalidArgument);
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        if metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(Error::InvalidArgument);
        }
    }
    let file = private_options()
        .write(true)
        .create(true)
        .truncate(false)
        .open(directory.join(lock_name))
        .map_err(|_| Error::Internal)?;
    require_private_file(&file)?;
    file.lock().map_err(|_| Error::Internal)?;
    Ok(file)
}

fn valid(entry: &Entry) -> bool {
    let valid_text =
        |value: &str, max: usize| !value.is_empty() && value.len() <= max && !value.contains('\0');
    valid_text(&entry.reference, 16 * 1024)
        && valid_text(&entry.filename, 1024)
        && entry
            .directory
            .as_ref()
            .is_none_or(|value| valid_text(value, 16 * 1024))
        && entry.title.as_ref().is_none_or(|value| valid_text(value, 4096))
        && entry.format.as_deref().is_none_or(|value| matches!(value, "4.0" | "4.1"))
}

fn load(directory: &Path) -> Result<Option<Vec<Entry>>, Error> {
    let file = match private_options().open(directory.join(INDEX)) {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => return Ok(None),
        Err(_) => return Err(Error::Internal),
    };
    require_private_file(&file)?;
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| Error::Internal)?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(Error::ResourceLimit);
    }
    let entries: Vec<Entry> = serde_json::from_slice(&bytes).map_err(|_| Error::InvalidDatabase)?;
    let mut seen = HashSet::new();
    if entries.len() > LIMIT
        || entries
            .iter()
            .any(|entry| !valid(entry) || !seen.insert(&entry.reference))
    {
        return Err(Error::InvalidDatabase);
    }
    Ok(Some(entries))
}

fn persist(directory: &Path, entries: &[Entry]) -> Result<(), Error> {
    let bytes = serde_json::to_vec(entries).map_err(|_| Error::Internal)?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(Error::ResourceLimit);
    }
    let mut staged = tempfile::NamedTempFile::new_in(directory).map_err(|_| Error::Internal)?;
    staged.write_all(&bytes).map_err(|_| Error::Internal)?;
    staged.as_file().sync_all().map_err(|_| Error::Internal)?;
    staged
        .persist(directory.join(INDEX))
        .map_err(|_| Error::Internal)?;
    #[cfg(unix)]
    File::open(directory)
        .and_then(|file| file.sync_all())
        .map_err(|_| Error::Internal)?;
    Ok(())
}

pub(crate) fn read(
    directory: &Path,
    legacy: Option<Vec<Entry>>,
) -> Result<Option<Vec<Entry>>, Error> {
    let _lock = lock(directory, "recent-vaults.lock")?;
    if let Some(entries) = load(directory)? {
        return Ok(Some(entries));
    }
    let Some(mut legacy) = legacy else {
        return Ok(None);
    };
    let mut seen = HashSet::new();
    legacy.retain(|entry| valid(entry) && seen.insert(entry.reference.clone()));
    legacy.truncate(LIMIT);
    persist(directory, &legacy)?;
    Ok(Some(legacy))
}

pub(crate) fn remember(directory: &Path, mut entry: Entry) -> Result<Option<String>, Error> {
    if !valid(&entry) {
        return Err(Error::InvalidArgument);
    }
    let _lock = lock(directory, "recent-vaults.lock")?;
    let mut entries = load(directory)?.unwrap_or_default();
    entries.retain(|old| {
        let same = old.reference == entry.reference;
        #[cfg(windows)]
        let same = same
            || crate::document_entry::same_recent_file_reference(&old.reference, &entry.reference);
        if same && entry.title.is_none() {
            entry.title = old.title.clone();
        }
        !same
    });
    entries.insert(0, entry);
    let retired = (entries.len() > LIMIT).then(|| entries.pop().unwrap().reference);
    persist(directory, &entries)?;
    Ok(retired)
}

pub(crate) fn remove(directory: &Path, reference: &str) -> Result<(), Error> {
    let _lock = lock(directory, "recent-vaults.lock")?;
    let mut entries = load(directory)?.unwrap_or_default();
    if let Some(index) = entries.iter().position(|entry| entry.reference == reference) {
        entries.remove(index);
        persist(directory, &entries)?;
    }
    Ok(())
}

pub(crate) fn name(directory: &Path, reference: &str, title: String) -> Result<(), Error> {
    let _lock = lock(directory, "recent-vaults.lock")?;
    let mut entries = load(directory)?.unwrap_or_default();
    let Some(entry) = entries.iter_mut().find(|item| item.reference == reference) else {
        return Ok(());
    };
    if entry.title.as_deref() == Some(title.as_str()) {
        return Ok(());
    }
    entry.title = Some(title);
    if !valid(entry) {
        return Err(Error::InvalidArgument);
    }
    persist(directory, &entries)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(windows)]
    #[test]
    fn private_index_rejects_a_file_symlink() {
        let root = tempfile::tempdir().unwrap();
        let target = root.path().join("synthetic.json");
        std::fs::write(&target, b"[]").unwrap();
        assert!(require_private_file(&private_options().open(&target).unwrap()).is_ok());

        let index = root.path().join(INDEX);
        match std::os::windows::fs::symlink_file(&target, index) {
            Ok(()) => {}
            Err(error) if error.raw_os_error() == Some(1314) => {
                eprintln!("skipped symlink assertion: Windows denied symlink creation");
                return;
            }
            Err(error) => panic!("could not create synthetic file symlink: {error}"),
        }
        assert!(matches!(load(root.path()), Err(Error::InvalidDatabase)));
    }

    fn entry(reference: &str, filename: &str) -> Entry {
        Entry {
            reference: reference.into(),
            filename: filename.into(),
            directory: None,
            title: None,
            format: None,
            read_only: false,
        }
    }

    #[cfg(windows)]
    #[test]
    fn reopening_a_windows_vault_merges_legacy_spelling_and_keeps_the_title() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("synthetic.kdbx");
        std::fs::write(&path, b"synthetic recent file").unwrap();
        let case_alias = root.path().join("SYNTHETIC.KDBX");
        let alias = if case_alias.exists() {
            &case_alias
        } else {
            &path
        };
        let old_reference = alias.to_str().unwrap().replace('\\', "/");
        assert_ne!(old_reference, path.to_str().unwrap());
        let mut previous = entry(&old_reference, "SYNTHETIC.KDBX");
        previous.title = Some("Synthetic title".into());
        read(root.path(), Some(vec![previous])).unwrap();
        remember(root.path(), entry(path.to_str().unwrap(), "synthetic.kdbx")).unwrap();
        let entries = read(root.path(), None).unwrap().unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].reference, path.to_str().unwrap());
        assert_eq!(entries[0].title.as_deref(), Some("Synthetic title"));
    }

    #[test]
    fn removes_one_file_reference_and_persists_empty_history() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        let legacy = || Some(vec![entry("one", "Same.kdbx"), entry("two", "Same.kdbx")]);
        read(root, legacy()).unwrap();
        remove(root, "one").unwrap();
        remove(root, "one").unwrap();
        let remaining = read(root, None).unwrap().unwrap();
        assert_eq!(remaining.len(), 1);
        assert_eq!(remaining[0].reference, "two");
        remove(root, "two").unwrap();
        assert!(read(root, legacy()).unwrap().unwrap().is_empty());
    }

    #[test]
    fn imports_once_and_reopens_newest_distinct_references() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        assert!(read(root, None).unwrap().is_none());
        read(
            root,
            Some(vec![entry("one", "Same.kdbx"), entry("two", "Same.kdbx")]),
        )
        .unwrap();
        remember(root, entry("two", "Renamed.kdbx")).unwrap();
        let result = read(root, Some(vec![entry("old", "Other.kdbx")]))
            .unwrap()
            .unwrap();
        assert_eq!(
            result
                .iter()
                .map(|item| item.reference.as_str())
                .collect::<Vec<_>>(),
            ["two", "one"]
        );
        assert_eq!(result[0].filename, "Renamed.kdbx");
    }

    #[test]
    fn reads_old_index_and_updates_name_without_reordering() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        let mut file = private_options().write(true).create_new(true)
            .open(root.join(INDEX)).unwrap();
        file.write_all(br#"[{"reference":"a","filename":"a.kdbx","directory":null},{"reference":"b","filename":"b.kdbx","directory":null}]"#).unwrap();
        drop(file);
        name(root, "b", "Shared vault".into()).unwrap();
        let entries = read(root, None).unwrap().unwrap();
        assert_eq!(entries[0].reference, "a");
        assert_eq!(entries[1].title.as_deref(), Some("Shared vault"));
        assert_eq!(entries[1].format, None);
        remember(root, entry("b", "b.kdbx")).unwrap();
        assert_eq!(read(root, None).unwrap().unwrap()[0].title.as_deref(), Some("Shared vault"));
    }

    #[test]
    fn retires_only_the_oldest_and_preserves_a_damaged_index() {
        let root = tempfile::tempdir().unwrap();
        let root = root.path();
        for index in 0..LIMIT {
            assert_eq!(
                remember(root, entry(&index.to_string(), "Same.kdbx")).unwrap(),
                None
            );
        }
        assert_eq!(
            remember(root, entry("latest", "Same.kdbx"))
                .unwrap()
                .as_deref(),
            Some("0")
        );
        assert_eq!(read(root, None).unwrap().unwrap().len(), LIMIT);
        std::fs::write(root.join(INDEX), "damaged").unwrap();
        assert_eq!(
            remember(root, entry("later", "Other.kdbx")),
            Err(Error::InvalidDatabase)
        );
        assert_eq!(
            std::fs::read_to_string(root.join(INDEX)).unwrap(),
            "damaged"
        );
    }

    #[cfg(windows)]
    #[test]
    fn an_index_reader_without_delete_sharing_does_not_lose_recent_vaults() {
        use std::os::windows::fs::OpenOptionsExt;

        const FILE_SHARE_READ: u32 = 1;
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        remember(root, entry("original", "Original.kdbx")).unwrap();
        let path = root.join(INDEX);
        let before = std::fs::read(&path).unwrap();
        let reader = OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .open(&path)
            .unwrap();

        assert!(remember(root, entry("new", "New.kdbx")).is_err());
        assert_eq!(std::fs::read(&path).unwrap(), before);
        drop(reader);
        remember(root, entry("new", "New.kdbx")).unwrap();
        let entries = read(root, None).unwrap().unwrap();
        assert_eq!(entries[0].reference, "new");
        assert_eq!(entries[1].reference, "original");
    }
}
