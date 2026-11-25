#!/usr/bin/env python3
"""Native/Swift batch transactions: one mutation, one save, KeePassXC reopen."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import json, os
from pathlib import Path
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_local_product import ROOT, checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
from verify_keepass_preservation import XC
from verify_keepassxc import checked as xc_checked

def main():
    target = ROOT / LEGACY_WRITE_TARGET
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_native", "--features", LEGACY_WRITE_FEATURE,
             "--release", "--target-dir", str(target)])
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
             "--example", "make_fixture", "--release"])
    binary = target / "batch-smoke"
    sources = ["FileAccess.swift", "WriteDirectoryAccess.swift", "ReadSourceBinding.swift",
               "LocalWriteBinding.swift", "RecoveryWorkspace.swift"]
    checked(["swiftc", *LEGACY_LOCAL_SWIFT_ARGS, "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / s) for s in sources],
             str(ROOT / "foundation/harness/batch_smoke.swift"),
             "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    with tempfile.TemporaryDirectory(prefix="keeplune-batch-") as temporary:
        base = Path(temporary)
        cases = []
        for mode in ["recycle", "move", "tags", "remove-tags", "copy"]:
            work = base / mode
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            checked([str(ROOT / "target/release/examples/make_fixture"), str(work / "input.kdbx")])
            checked([str(binary), str(work), mode])
            xml = xc_checked([XC, "export", str(work / "rust.kdbx")], secret=b"fixture-only\n").stdout
            root = ET.fromstring(xml)
            entries = [entry for group in root.findall(".//Group") for entry in group.findall("Entry")]
            if len(entries) != (4 if mode == "copy" else 2):
                raise RuntimeError(f"batch changed entry cardinality: {len(entries)}")
            if mode == "copy":
                ids = [entry.findtext("UUID") for entry in entries]
                if len(set(ids)) != 4:
                    raise RuntimeError("batch copy reused an entry UUID")
            elif mode == "tags":
                for entry in entries:
                    tags = (entry.findtext("Tags") or "").split(",")
                    if not {"alpha", "beta"}.issubset(set(tags)):
                        raise RuntimeError("batch tags missing on an entry")
            elif mode == "remove-tags":
                for entry in entries:
                    tags = set((entry.findtext("Tags") or "").split(","))
                    if "alpha" in tags or "beta" not in tags:
                        raise RuntimeError("batch removed an unintended tag or retained alpha")
            elif mode == "recycle":
                grouped = [g for g in root.findall(".//Group") if len(g.findall("Entry")) == 2]
                if len(grouped) != 1 or len(root.findall("./Group")) != 0:
                    raise RuntimeError("batch trash did not move both entries into one recycle group")
            else:
                destination = [g for g in root.findall(".//Group")
                               if (g.findtext("Name") or "") == "BATCH_DEST"]
                if len(destination) != 1 or len(destination[0].findall("Entry")) != 2:
                    raise RuntimeError("batch move did not place both entries in the destination")
            cases.append({"mode": mode, "batch": "two entries", "single_save": "passed",
                          "keepassxc_reopen": "passed"})
        print(json.dumps({"synthetic_only": True, "cases": cases,
                          "case_count": len(cases)}))

if __name__ == "__main__":
    main()
