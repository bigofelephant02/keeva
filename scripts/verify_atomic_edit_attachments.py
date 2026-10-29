#!/usr/bin/env python3
"""Four-mode synthetic Native atomic edit/recovery, independently read by XC."""
import copy
import json
import os
import re
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from verify_local_product import ROOT, checked
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments
from verify_edit_move import parent_path, feature_snapshot
from verify_preservation import normalize


def normalized_entry(entry, pool):
    wrapper = ET.Element("KeePassFile")
    ET.SubElement(wrapper, "Meta")
    group = ET.SubElement(ET.SubElement(wrapper, "Root"), "Group")
    group.append(copy.deepcopy(entry))
    return normalize(ET.tostring(wrapper), pool)


def main():
    checked(["python3", "scripts/verify_keepass_engine.py"])
    target = ROOT / "target/local-product"
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_native", "--features", "local-product", "--release", "--target-dir", str(target)])
    binary = target / "atomic-attachments-smoke"
    sources = ["FileAccess.swift", "WriteDirectoryAccess.swift", "ReadSourceBinding.swift", "LocalWriteBinding.swift", "RecoveryWorkspace.swift"]
    checked(["swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / source) for source in sources],
             str(ROOT / "foundation/harness/attachments_smoke.swift"), "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    cases = []
    with tempfile.TemporaryDirectory(prefix="keeplune-atomic-edit-") as temporary:
        for mode in ["password", "combo", "keyfile", "empty-combo"]:
            work = Path(temporary) / mode
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            checked([str(SDK), str(DLL), "create-fields", str(work), "aes-aes", mode])
            original = (work / "input.kdbx").read_bytes()
            secret, auth, _ = authentication(mode, work)
            before = xc_export(XC, work / "input.kdbx", auth, secret)
            before_pool = xc_attachments(work / "input.kdbx", before, auth, secret, work)
            before_xml = ET.fromstring(before)
            old = next(entry for entry in before_xml.findall(".//Group/Entry")
                       if parent_path(before, entry.findtext("UUID"))[-1:] == ["Nested 合成"])
            identity = old.findtext("UUID")
            probe = subprocess.run([str(binary), str(work), mode, "atomic"], capture_output=True, timeout=60)
            if probe.returncode:
                safe = re.fullmatch(rb"ATTACHMENT_(INVARIANT|CORE)_([0-9]+)\n", probe.stderr)
                raise RuntimeError("Atomic probe " + safe.group(1).decode() + " " + safe.group(2).decode()
                                   if safe else "Atomic probe failed without safe category")
            after = xc_export(XC, work / "rust.kdbx", auth, secret)
            xc_attachments(work / "rust.kdbx", after, auth, secret, work, expected_exports=3,
                           expected_bytes={"shared.bin": bytes([0, 1, 255, 7]), "added.bin": bytes([9, 0, 253, 44]), "empty.bin": b""})
            before_feature, after_feature = feature_snapshot(before, identity), feature_snapshot(after, identity)
            expected_fields = dict(before_feature["fields"], Title="SYNTHETIC_ATOMIC_EDIT", Password="SYNTHETIC_ATOMIC_PASSWORD")
            if after_feature["fields"] != expected_fields or after_feature["protected"]["Password"] != "True":
                raise RuntimeError("Atomic field edit differs")
            if after_feature["path"] != before_feature["path"] or after_feature["custom_icon"] != before_feature["custom_icon"]:
                raise RuntimeError("Entry identity/location/icon changed")
            if after_feature["tags"] != "synthetic-atomic" or after_feature["attachment_names"] != ["added.bin", "empty.bin"]:
                raise RuntimeError("Atomic tag/attachment edit differs")
            after_xml = ET.fromstring(after)
            edited = next(entry for entry in after_xml.findall(".//Group/Entry") if entry.findtext("UUID") == identity)
            old_history, new_history = old.findall("History/Entry"), edited.findall("History/Entry")
            if len(new_history) != len(old_history) + 1:
                raise RuntimeError("Atomic edit appended more than one history snapshot")
            prior = copy.deepcopy(old)
            if prior.find("History") is not None:
                prior.remove(prior.find("History"))
            expected_history = old_history + [prior]
            # This fixture's original binaries share one known byte sequence.
            # Check history XML/relationships using the independently read source
            # pool; current new bytes were exported by entry/name above, avoiding
            # XC XML's non-unique Ref IDs for distinct newly written binaries.
            if any(normalized_entry(a, before_pool) != normalized_entry(b, before_pool)
                   for a, b in zip(expected_history, new_history)):
                raise RuntimeError("History order or prior snapshot metadata changed")
            parent = next(group for group in after_xml.findall(".//Group") if edited in list(group))
            index = list(parent).index(edited)
            parent.remove(edited)
            parent.insert(index, copy.deepcopy(old))
            if normalize(before, before_pool) != normalize(ET.tostring(after_xml), before_pool):
                raise RuntimeError("Unedited semantics changed")
            if (work / "input.kdbx").read_bytes() != original:
                raise RuntimeError("Independent source changed")
            cases.append({"credentials": mode, "profile": "aes-aes", "atomic_edit_one_history": "passed",
                          "permission_failure_lock_and_recovery": "passed", "keepassxc_current_attachment_bytes": "passed",
                          "history_xml_and_original_semantics": "passed"})
    print(json.dumps({"synthetic_only": True, "cases": cases,
                      "limits": ["No GUI/App Sandbox proof", "No new independent history-only binary byte proof"]}))


if __name__ == "__main__":
    main()
