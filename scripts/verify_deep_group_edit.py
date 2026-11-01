#!/usr/bin/env python3
"""80-level group rename through Native/Swift, verified by KeePassXC."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_local_product import ROOT, checked
from verify_keepass_preservation import XC
from verify_keepassxc import checked as xc_checked

def main():
    target = ROOT / "target/local-product"
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_native", "--features", "local-product",
             "--release", "--target-dir", str(target)])
    binary = target / "deep-group-smoke"
    sources = ["FileAccess.swift", "WriteDirectoryAccess.swift", "ReadSourceBinding.swift",
               "LocalWriteBinding.swift", "RecoveryWorkspace.swift"]
    checked(["swiftc", *LEGACY_LOCAL_SWIFT_ARGS, "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / s) for s in sources],
             str(ROOT / "foundation/harness/deep_group_smoke.swift"),
             "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    with tempfile.TemporaryDirectory(prefix="keeplune-deep-edit-") as temporary:
        work = Path(temporary)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        checked([str(ROOT / "target/release/examples/make_deep_group_fixture"), str(work / "input.kdbx")])
        before = (work / "input.kdbx").read_bytes()
        checked([str(binary), str(work)])
        after = (work / "rust.kdbx").read_bytes()
        xml = xc_checked([XC, "export", str(work / "rust.kdbx")], secret=b"fixture-only\n").stdout
        root = ET.fromstring(xml)
        group = root.find("Root/Group")
        paths = []

        def walk(node, parents):
            name = node.findtext("Name") or ""
            current = parents + [name]
            if name:
                paths.append(current)
            for child in node.findall("Group"):
                walk(child, current)

        walk(group, [])
        duplicates = [path for path in paths if path[-1] == "Synthetic depth 40"]
        if len(duplicates) != 2 or len({tuple(path) for path in duplicates}) != 2:
            raise RuntimeError("duplicate deep group paths are not distinct")
        destination = [path for path in paths if path[-1] == "SYNTHETIC_GROUP_CLOSURE_DEST"]
        if len(destination) != 1:
            raise RuntimeError("group closure destination missing")
        if not any(path[-2:] == ["SYNTHETIC_GROUP_CLOSURE_DEST", "Synthetic depth 40"] for path in paths):
            raise RuntimeError("deep group did not move under the destination")
        if any(path[-1] == "SYNTHETIC_DEEP_RENAMED" for path in paths):
            raise RuntimeError("stale rename survived")
        if len(paths) != 82:
            raise RuntimeError(f"group cardinality changed: {len(paths)}")
        tagged = [
            node
            for node in root.iter("Group")
            if {"deep-tag", "group-tag"}.issubset(
                set((node.findtext("Tags") or "").replace(";", ",").split(","))
            )
        ]
        if len(tagged) != 1 or (tagged[0].findtext("Name") or "") != "Synthetic depth 40":
            raise RuntimeError(
                "group tags were not written: "
                + repr([(n.findtext("Name"), n.findtext("Tags")) for n in root.iter("Group") if n.findtext("Tags")])
            )
        if (work / "input.kdbx").read_bytes() != before:
            raise RuntimeError("independent source changed")
        print(json.dumps({"synthetic_only": True, "depth": 80, "native_rename_save": "passed",
                          "keepassxc_reopen": "passed", "source_sha256": hashlib.sha256(before).hexdigest(),
                          "saved_sha256": hashlib.sha256(after).hexdigest(), "source_unchanged": True}))

if __name__ == "__main__":
    main()
