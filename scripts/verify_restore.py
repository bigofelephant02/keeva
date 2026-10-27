#!/usr/bin/env python3
"""Synthetic Native/Swift backup restore with pre-restore snapshot and KeePassXC reopen."""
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
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
             "--example", "make_fixture", "--release"])
    binary = target / "restore-smoke"
    sources = ["FileAccess.swift", "WriteDirectoryAccess.swift", "ReadSourceBinding.swift",
               "LocalWriteBinding.swift", "RecoveryWorkspace.swift"]
    checked(["swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / s) for s in sources],
             str(ROOT / "foundation/harness/restore_smoke.swift"),
             "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    with tempfile.TemporaryDirectory(prefix="keeplune-restore-") as temporary:
        work = Path(temporary)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "input.kdbx")])
        checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "backup-source.kdbx")])
        original = (work / "input.kdbx").read_bytes()
        backup = (work / "backup-source.kdbx").read_bytes()
        checked([str(binary), str(work)])
        restored = (work / "rust.kdbx").read_bytes()
        if restored != backup:
            raise RuntimeError("restored file differs from backup")
        if (work / "input.kdbx").read_bytes() != original:
            raise RuntimeError("original source changed")
        xml = xc_checked([XC, "export", str(work / "rust.kdbx")], secret=b"fixture-only\n").stdout
        entries = ET.fromstring(xml).findall(".//Group/Entry")
        if len(entries) < 2:
            raise RuntimeError("restored backup did not open in KeePassXC")
        high = list((work / "backups").glob("*-h-*.kdbx"))
        if not high:
            raise RuntimeError("pre-restore high-risk snapshot missing")
        print(json.dumps({"synthetic_only": True, "restore": "passed",
                          "keepassxc_reopen": "passed",
                          "pre_restore_high_risk": len(high),
                          "source_unchanged": True,
                          "original_sha256": hashlib.sha256(original).hexdigest(),
                          "restored_sha256": hashlib.sha256(restored).hexdigest()}))

if __name__ == "__main__":
    main()
