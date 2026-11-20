#!/usr/bin/env python3
"""Native/Swift save conflict after an external writer changes the vault."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

from verify_local_product import ROOT, checked

def main():
    target = ROOT / LEGACY_WRITE_TARGET
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_native", "--features", LEGACY_WRITE_FEATURE,
             "--release", "--target-dir", str(target)])
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
             "--example", "make_fixture", "--release"])
    binary = target / "conflict-smoke"
    sources = ["FileAccess.swift", "WriteDirectoryAccess.swift", "ReadSourceBinding.swift",
               "LocalWriteBinding.swift", "RecoveryWorkspace.swift"]
    checked(["swiftc", *LEGACY_LOCAL_SWIFT_ARGS, "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / s) for s in sources],
             str(ROOT / "foundation/harness/conflict_smoke.swift"),
             "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    with tempfile.TemporaryDirectory(prefix="keeplune-conflict-") as temporary:
        work = Path(temporary)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "input.kdbx")])
        original = (work / "input.kdbx").read_bytes()
        result = checked([str(binary), str(work)])
        if not result.stdout.startswith(b"PASS:"):
            raise RuntimeError("conflict harness did not pass")
        external = (work / "rust.kdbx").read_bytes()
        if external != b"external writer replaced this file\n":
            raise RuntimeError("external bytes were overwritten")
        if (work / "input.kdbx").read_bytes() != original:
            raise RuntimeError("source changed during conflict")
        print(json.dumps({"synthetic_only": True, "external_modification": "detected",
                          "save": "refused", "external_bytes_preserved": True,
                          "source_sha256": hashlib.sha256(original).hexdigest(),
                          "external_sha256": hashlib.sha256(external).hexdigest()}))

if __name__ == "__main__":
    main()
