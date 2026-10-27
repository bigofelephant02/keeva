#!/usr/bin/env python3
"""80-level group rename through Native/Swift, verified by KeePassXC."""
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
    checked(["swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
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
        levels, renamed = 0, 0
        while group is not None:
            name = group.findtext("Name")
            if levels == 80:
                if name != "SYNTHETIC_DEEP_RENAMED":
                    raise RuntimeError("deepest group was not renamed")
                renamed += 1
            elif levels > 0 and name != f"Synthetic depth {levels}":
                raise RuntimeError(f"group path changed at depth {levels}")
            levels += 1
            group = group.find("Group")
        if levels != 81 or renamed != 1:
            raise RuntimeError("deep group cardinality changed")
        if (work / "input.kdbx").read_bytes() != before:
            raise RuntimeError("independent source changed")
        print(json.dumps({"synthetic_only": True, "depth": 80, "native_rename_save": "passed",
                          "keepassxc_reopen": "passed", "source_sha256": hashlib.sha256(before).hexdigest(),
                          "saved_sha256": hashlib.sha256(after).hexdigest(), "source_unchanged": True}))

if __name__ == "__main__":
    main()
