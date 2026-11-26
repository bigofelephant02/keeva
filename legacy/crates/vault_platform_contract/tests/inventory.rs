//! Inventory consistency (docs/dev/testing.md §1 question 2; AGENTS.md "删除功能连同入口、绑定一起移除").
//!
//! Guards two drifts that compile cleanly but break the first principle:
//! 1. The macOS host dispatches or emits a channel method that is not in the
//!    audited list `config/first-principle-platform-ports.toml`, or the list
//!    keeps a method no Swift source mentions any more.
//! 2. `keeplune.h` and the Rust `extern "C"` exports disagree.
//!
//! Each failure names the exact method or symbol.

use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn files(dir: &Path, ext: &str, out: &mut Vec<PathBuf>) {
    for entry in fs::read_dir(dir).unwrap_or_else(|e| panic!("read {}: {e}", dir.display())) {
        let path = entry.unwrap().path();
        if path.is_dir() {
            files(&path, ext, out);
        } else if path.extension().is_some_and(|x| x == ext) {
            out.push(path);
        }
    }
}

fn read_all(dir: &str, ext: &str) -> String {
    let mut paths = Vec::new();
    files(&root().join(dir), ext, &mut paths);
    paths.sort();
    paths
        .iter()
        .map(|p| fs::read_to_string(p).unwrap())
        .collect::<Vec<_>>()
        .join("\n")
}

/// Every quoted string inside the `[macos]` table of the ports file.
fn listed_ports() -> BTreeSet<String> {
    let text =
        fs::read_to_string(root().join("config/first-principle-platform-ports.toml")).unwrap();
    let mut in_macos = false;
    let mut out = BTreeSet::new();
    for line in text.lines() {
        let line = line.split('#').next().unwrap().trim();
        if line.starts_with('[') && !line.contains('"') {
            in_macos = line == "[macos]";
            continue;
        }
        if in_macos {
            out.extend(quoted(line));
        }
    }
    out
}

fn quoted(text: &str) -> Vec<String> {
    text.split('"')
        .skip(1)
        .step_by(2)
        .map(str::to_owned)
        .collect()
}

/// Literal names after a prefix such as `case "` or `invokeMethod("`.
fn after(text: &str, prefix: &str) -> BTreeSet<String> {
    text.match_indices(prefix)
        .filter_map(|(i, _)| {
            let rest = &text[i + prefix.len()..];
            let end = rest.find('"')?;
            let name = &rest[..end];
            (!name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || c == ':'))
                .then(|| name.to_owned())
        })
        .collect()
}

#[test]
fn every_swift_channel_method_is_listed() {
    let swift = read_all("apps/desktop/macos/Runner", "swift");
    let listed = listed_ports();
    let mut used = after(&swift, "case \"");
    used.extend(after(&swift, "invokeMethod(\""));
    let unlisted: Vec<_> = used.difference(&listed).collect();
    assert!(
        unlisted.is_empty(),
        "Swift host dispatches methods missing from config/first-principle-platform-ports.toml \
         (add them to the capability list first, or remove the entry point): {unlisted:?}"
    );
}

#[test]
fn every_listed_method_still_exists_in_swift() {
    let swift = read_all("apps/desktop/macos/Runner", "swift");
    let present: BTreeSet<_> = quoted(&swift).into_iter().collect();
    let stale: Vec<_> = listed_ports()
        .into_iter()
        .filter(|n| !present.contains(n))
        .collect();
    assert!(
        stale.is_empty(),
        "config/first-principle-platform-ports.toml lists methods no Swift source mentions \
         (remove them together with the retired feature): {stale:?}"
    );
}

#[test]
fn header_matches_rust_exports() {
    // Test-only ABI behind the `acceptance-storage-probe` feature; never in keeplune.h.
    const TEST_ONLY: &str = "kl_acceptance_probe_";
    let header = fs::read_to_string(root().join("crates/vault_native/include/keeplune.h")).unwrap();
    let rust = read_all("crates/vault_native/src", "rs");
    let declared: BTreeSet<_> = symbols(&header, "").into_iter().collect();
    let exported: BTreeSet<_> = symbols(&rust, "extern \"C\" fn ")
        .into_iter()
        .filter(|s| !s.starts_with(TEST_ONLY))
        .collect();
    let header_only: Vec<_> = declared.difference(&exported).collect();
    let rust_only: Vec<_> = exported.difference(&declared).collect();
    assert!(
        header_only.is_empty() && rust_only.is_empty(),
        "keeplune.h and vault_native exports disagree. \
         declared but not exported: {header_only:?}; exported but not declared: {rust_only:?}"
    );
}

/// `kl_*` identifiers followed by `(`, optionally only after a prefix.
fn symbols(text: &str, prefix: &str) -> Vec<String> {
    let needle = format!("{prefix}kl_");
    text.match_indices(&needle)
        .filter_map(|(i, _)| {
            let start = i + prefix.len();
            if prefix.is_empty() {
                let prev = text[..start].chars().next_back();
                if prev.is_some_and(|c| c.is_ascii_alphanumeric() || c == '_') {
                    return None;
                }
            }
            let rest = &text[start..];
            let end = rest.find(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))?;
            rest[end..]
                .trim_start()
                .starts_with('(')
                .then(|| rest[..end].to_owned())
        })
        .collect()
}
