#!/usr/bin/env python3
"""Synthetic Native atomic creation/recovery -> independent KeePassXC reopen.

Four credential modes, AES KDF/cipher. Does not prove GUI or App Sandbox acceptance.
Decrypted XML and attachment bytes stay in memory/private temporary directories.
"""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_local_product import ROOT, checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments
from verify_preservation import normalize, changed_paths


def main():
    checked(["python3", "scripts/interop/verify_keepass_engine.py"])
    target = ROOT / LEGACY_WRITE_TARGET
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_native", "--features", LEGACY_WRITE_FEATURE, "--release",
             "--target-dir", str(target)])
    binary = target / "create-attachments-smoke"
    sources = ["FileAccess.swift", "WriteDirectoryAccess.swift", "ReadSourceBinding.swift",
               "LocalWriteBinding.swift", "RecoveryWorkspace.swift"]
    checked(["swiftc", *LEGACY_LOCAL_SWIFT_ARGS, "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / source) for source in sources],
             str(ROOT / "foundation/harness/management_smoke.swift"),
             "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    cases = []
    with tempfile.TemporaryDirectory(prefix="keeplune-create-attachments-") as temporary:
        for mode in ["password", "combo", "keyfile", "empty-combo"]:
            work = Path(temporary) / mode
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            checked([str(SDK), str(DLL), "create-fields", str(work), "aes-aes", mode])
            original = (work / "input.kdbx").read_bytes()
            secret, auth, _ = authentication(mode, work)
            before = xc_export(XC, work / "input.kdbx", auth, secret)
            before_pool = xc_attachments(work / "input.kdbx", before, auth, secret, work)
            probe = subprocess.run([str(binary), str(work), mode, "attachments"],
                                   capture_output=True, timeout=60)
            if probe.returncode:
                safe = re.fullmatch(rb"MANAGEMENT_(INVARIANT|CORE)_([0-9]+)\n", probe.stderr)
                raise RuntimeError("Native creation probe " + safe.group(1).decode() + " " + safe.group(2).decode()
                                   if safe else "Native creation probe failed without safe category")
            after = xc_export(XC, work / "rust.kdbx", auth, secret)
            xc_attachments(work / "rust.kdbx", after, auth, secret, work,
                                        expected_exports=4, expected_bytes={
                                            "shared.bin": bytes([0, 1, 255, 7]),
                                            "created.bin": bytes([9, 0, 253]), "empty.bin": b""})
            xml = ET.fromstring(after)
            root = xml.find("Root/Group")
            groups = [group for group in root.findall("Group")
                      if group.findtext("Name") == "SYNTHETIC_RENAMED_GROUP"]
            if len(groups) != 1 or len(groups[0].findall("Entry")) != 1:
                raise RuntimeError("Atomic creation produced an unexpected entry count")
            entry = groups[0].find("Entry")
            expected = {
                "Title": "SYNTHETIC_CREATED_TITLE", "UserName": "SYNTHETIC_CREATED_USERNAME",
                "Password": "SYNTHETIC_CREATED_PASSWORD", "URL": "https://synthetic.invalid/created",
                "Notes": "合成新建\n第二行", "Synthetic created custom": "SYNTHETIC_CREATED_CUSTOM"}
            actual = {field.findtext("Key"): field.findtext("Value") for field in entry.findall("String")}
            if actual != expected or entry.findall("History/Entry"):
                raise RuntimeError("Created fields or initial history differ")
            if set(binary.findtext("Key") for binary in entry.findall("Binary")) != {"created.bin", "empty.bin"}:
                raise RuntimeError("Created attachment names differ")
            if "synthetic-new-tag" not in (entry.findtext("Tags") or "").split(","):
                raise RuntimeError("Created tags differ")
            root.remove(groups[0])
            # XC XML export can label distinct current binaries Ref="0". The
            # new bytes were independently exported above by entry/name; build
            # the comparison pool again from only retained source entries so a
            # new empty binary cannot overwrite the shared source digest.
            retained_xml = ET.tostring(xml)
            retained_pool = xc_attachments(work / "rust.kdbx", retained_xml, auth, secret, work)
            old_semantics, new_semantics = normalize(before, before_pool), normalize(retained_xml, retained_pool)
            if old_semantics != new_semantics:
                raise RuntimeError("Existing source structural differences: " + ",".join(changed_paths(old_semantics, new_semantics)))
            if (work / "input.kdbx").read_bytes() != original:
                raise RuntimeError("Independent source changed")
            cases.append({"credentials": mode, "profile": "aes-aes",
                          "source_sha256": hashlib.sha256(original).hexdigest(),
                          "atomic_revision_duplicate_refusal_locked_refusal_recovery": "passed",
                          "keepassxc_fields_tags_two_attachments_and_no_history": "passed",
                          "existing_semantics_and_source_unchanged": True})
    print(json.dumps({"synthetic_only": True, "cases": cases,
                      "scope": "Native ABI and production Swift; no GUI/App Sandbox proof"}))


if __name__ == "__main__":
    main()
