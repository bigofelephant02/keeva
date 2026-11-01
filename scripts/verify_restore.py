#!/usr/bin/env python3
"""Synthetic Native/Swift backup restore with pre-restore snapshot and KeePassXC reopen."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS
import hashlib
import argparse
import re
import sys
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
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--transport', choices=['private', 'scoped'], default='private')
    options = parser.parse_args()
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
    checked(["swiftc", *LEGACY_LOCAL_SWIFT_ARGS, "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / s) for s in sources],
             str(ROOT / "foundation/harness/legacy_recovery_retirement.swift"),
             str(ROOT / "foundation/harness/legacy_saved_recovery_cleanup.swift"),
             str(ROOT / "foundation/harness/legacy_editing_authorization.swift"), str(ROOT / "foundation/harness/restore_smoke.swift"),
             str(ROOT / "foundation/harness/restore_epoch_probe.swift"),
             "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    with tempfile.TemporaryDirectory(prefix="keeplune-restore-") as temporary:
        base = Path(temporary)
        cases = []
        for mode in ["normal", "different-password", "wrong-password", "corrupt-backup", "read-only-vault", "locked-vault", "externally-modified", "inflight-lock", "inflight-shutdown", "inflight-revoke", "outer-revoked", "single-retention", "single-retention-readonly", "zero-retention", "saved-draft", "saved-draft-readonly-vault", "saved-draft-readonly-recovery", "unsaved-draft", "cold-unsaved-draft", "cold-conflicting-draft"]:
            work = base / mode
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "input.kdbx")])
            checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "backup-source.kdbx")])
            if "draft" in mode:
                (work / "backup-source.kdbx").write_bytes((work / "input.kdbx").read_bytes())
            original = (work / "input.kdbx").read_bytes()
            expected_current = original
            if mode in ('externally-modified', 'cold-conflicting-draft'):
                checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "external.kdbx")])
                expected_current = (work / "external.kdbx").read_bytes()
            arguments = [str(binary), str(work), f"scoped:{mode}" if options.transport == "scoped" else mode]
            if mode == "different-password":
                xc_checked([XC, "db-edit", "-p", str(work / "backup-source.kdbx")],
                        secret=b"fixture-only\nbackup-only\nbackup-only\n")
                arguments += ["backup-only"]
            backup = (work / "backup-source.kdbx").read_bytes()
            print(f'restore-case {options.transport}:{mode}', file=sys.stderr, flush=True)
            result = subprocess.run(arguments, capture_output=True, timeout=180)
            if result.returncode:
                marker = re.search(rb'RESTORE_(?:INVARIANT|CORE)_\d+', result.stderr)
                detail = marker.group().decode() if marker else 'platform-or-harness-failure'
                raise RuntimeError(f'restore {options.transport}/{mode} failed: {detail}')
            if not result.stdout.startswith(b"PASS:"):
                raise RuntimeError("restore harness did not report a pass")
            if (work / "expected-current.kdbx").exists():
                expected_current = (work / "expected-current.kdbx").read_bytes()
            if (work / "input.kdbx").read_bytes() != original:
                raise RuntimeError("original source changed")
            high = list((work / "backups").glob("*-h-*.kdbx"))
            if mode in ("normal", "different-password", "outer-revoked", "single-retention", "saved-draft"):
                restored = (work / "rust.kdbx").read_bytes()
                if restored != backup:
                    raise RuntimeError("restored file differs from backup")
                secret = b"backup-only\n" if mode == "different-password" else b"fixture-only\n"
                xml = xc_checked([XC, "export", str(work / "rust.kdbx")], secret=secret).stdout
                if len(ET.fromstring(xml).findall(".//Group/Entry")) < 2:
                    raise RuntimeError("restored backup did not open in KeePassXC")
                if not high:
                    raise RuntimeError("pre-restore high-risk snapshot missing")
                cases.append({"mode": mode, "restore": "uncertain_verified_published" if mode == "outer-revoked" else "passed", "keepassxc_reopen": "passed",
                              "pre_restore_high_risk": len(high),
                              "restored_sha256": hashlib.sha256(restored).hexdigest()})
            else:
                if (work / "rust.kdbx").read_bytes() != expected_current:
                    raise RuntimeError("refused restore changed the current vault")
                if mode in ("read-only-vault", "single-retention-readonly", "saved-draft-readonly-vault", "saved-draft-readonly-recovery"):
                    if not high:
                        raise RuntimeError("failed restore did not keep its pre-restore snapshot")
                elif high:
                    raise RuntimeError("refused restore created a pre-restore snapshot")
                if mode == "single-retention-readonly":
                    selected = [path for path in (work / 'backups').glob('*-a-*.kdbx')
                                if path.read_bytes() == backup]
                    if not selected:
                        raise RuntimeError('failed restore lost its selected backup input')
                cases.append({"mode": mode, "restore": "refused", "current_unchanged": True,
                              "protection_snapshot": bool(high),
                              "selected_input_preserved": mode == "single-retention-readonly"})
        print(json.dumps({"synthetic_only": True, "transport": options.transport, "cases": cases, "case_count": len(cases),
                          "normal_source_unchanged": True}))

if __name__ == "__main__":
    main()
