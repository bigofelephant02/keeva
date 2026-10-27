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
        base = Path(temporary)
        cases = []
        for mode in ["normal", "different-password", "wrong-password", "corrupt-backup", "read-only-vault"]:
            work = base / mode
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "input.kdbx")])
            checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "backup-source.kdbx")])
            original = (work / "input.kdbx").read_bytes()
            arguments = [str(binary), str(work), mode]
            if mode == "different-password":
                xc_checked([XC, "db-edit", "-p", str(work / "backup-source.kdbx")],
                        secret=b"fixture-only\nbackup-only\nbackup-only\n")
                arguments += [str(work / "backups"), "backup-only"]
            backup = (work / "backup-source.kdbx").read_bytes()
            result = checked(arguments)
            if not result.stdout.startswith(b"PASS:"):
                raise RuntimeError("restore harness did not report a pass")
            if (work / "input.kdbx").read_bytes() != original:
                raise RuntimeError("original source changed")
            high = list((work / "backups").glob("*-h-*.kdbx"))
            if mode in ("normal", "different-password"):
                restored = (work / "rust.kdbx").read_bytes()
                if restored != backup:
                    raise RuntimeError("restored file differs from backup")
                secret = b"backup-only\n" if mode == "different-password" else b"fixture-only\n"
                xml = xc_checked([XC, "export", str(work / "rust.kdbx")], secret=secret).stdout
                if len(ET.fromstring(xml).findall(".//Group/Entry")) < 2:
                    raise RuntimeError("restored backup did not open in KeePassXC")
                if not high:
                    raise RuntimeError("pre-restore high-risk snapshot missing")
                cases.append({"mode": mode, "restore": "passed", "keepassxc_reopen": "passed",
                              "pre_restore_high_risk": len(high),
                              "restored_sha256": hashlib.sha256(restored).hexdigest()})
            else:
                if (work / "rust.kdbx").read_bytes() != original:
                    raise RuntimeError("refused restore changed the current vault")
                if mode == "read-only-vault":
                    if not high:
                        raise RuntimeError("failed restore did not keep its pre-restore snapshot")
                elif high:
                    raise RuntimeError("refused restore created a pre-restore snapshot")
                cases.append({"mode": mode, "restore": "refused", "current_unchanged": True,
                              "protection_snapshot": bool(high)})
        print(json.dumps({"synthetic_only": True, "cases": cases, "case_count": len(cases),
                          "normal_source_unchanged": True}))

if __name__ == "__main__":
    main()
