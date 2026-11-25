#!/usr/bin/env python3
"""Four-mode synthetic Native atomic edit/recovery, independently read by XC."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import copy
import argparse
import json
import os
import re
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from verify_local_product import ROOT, checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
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
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--remove-standard-fields", action="store_true")
    args = parser.parse_args()
    checked(["python3", "scripts/interop/verify_keepass_engine.py"])
    target = ROOT / LEGACY_WRITE_TARGET
    checked(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
             "--locked", "-p", "vault_native", "--features", LEGACY_WRITE_FEATURE, "--release", "--target-dir", str(target)])
    binary = target / "atomic-attachments-smoke"
    sources = ["FileAccess.swift", "WriteDirectoryAccess.swift", "ReadSourceBinding.swift", "LocalWriteBinding.swift", "RecoveryWorkspace.swift"]
    checked(["swiftc", *LEGACY_LOCAL_SWIFT_ARGS, "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
             *[str(ROOT / "native/apple" / source) for source in sources],
             str(ROOT / "foundation/harness/attachments_smoke.swift"), "-I", str(ROOT / "crates/vault_native/include"),
             str(target / "release/libvault_native.a"), "-o", str(binary)])
    cases = []
    with tempfile.TemporaryDirectory(prefix="keeplune-atomic-edit-") as temporary:
        for mode in ["password", "combo", "keyfile", "empty-combo"]:
            work = Path(temporary) / mode
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            checked([str(SDK), str(DLL), "create-standard-fields" if args.remove_standard_fields else "create-fields", str(work), "aes-aes", mode])
            original = (work / "input.kdbx").read_bytes()
            secret, auth, _ = authentication(mode, work)
            before = xc_export(XC, work / "input.kdbx", auth, secret)
            before_pool = xc_attachments(work / "input.kdbx", before, auth, secret, work)
            before_xml = ET.fromstring(before)
            old = next(entry for entry in before_xml.findall(".//Group/Entry")
                       if parent_path(before, entry.findtext("UUID"))[-1:] == ["Nested 合成"])
            identity = old.findtext("UUID")
            probe = subprocess.run([str(binary), str(work), mode, "standard-fields" if args.remove_standard_fields else "atomic"], capture_output=True, timeout=60)
            if probe.returncode:
                safe = re.fullmatch(rb"ATTACHMENT_(INVARIANT|CORE)_([0-9]+)\n", probe.stderr)
                raise RuntimeError("Atomic probe " + safe.group(1).decode() + " " + safe.group(2).decode()
                                   if safe else "Atomic probe failed without safe category")
            after = xc_export(XC, work / "rust.kdbx", auth, secret)
            if args.remove_standard_fields:
                checked([str(SDK), str(DLL), "compare-standard-fields", str(work), "aes-aes", mode])
            if not args.remove_standard_fields:
                xc_attachments(work / "rust.kdbx", after, auth, secret, work, expected_exports=3,
                           expected_bytes={"shared.bin": bytes([0, 1, 255, 7]), "added.bin": bytes([9, 0, 253, 44]), "empty.bin": b""})
            before_feature, after_feature = feature_snapshot(before, identity), feature_snapshot(after, identity)
            expected_fields = ({key: value for key, value in before_feature["fields"].items()
                                if key not in {"Title", "UserName", "Password", "URL", "Notes"}}
                               if args.remove_standard_fields else dict(before_feature["fields"], Title="SYNTHETIC_ATOMIC_EDIT", Password="SYNTHETIC_ATOMIC_PASSWORD"))
            expected_protection = {key: value for key, value in before_feature["protected"].items() if key in expected_fields}
            if not args.remove_standard_fields:
                expected_protection["Password"] = "True"
            observed_fields, observed_protection = dict(after_feature["fields"]), dict(after_feature["protected"])
            if args.remove_standard_fields:
                # XC creates empty standard fields in its export model; KeePass
                # independently checks their absence in the actual KDBX above.
                for key in ["Title", "UserName", "Password", "URL", "Notes"]:
                    if observed_fields.pop(key, None) not in (None, ""):
                        raise RuntimeError("Removed standard field still has content")
                    observed_protection.pop(key, None)
            if observed_fields != expected_fields or observed_protection != expected_protection:
                raise RuntimeError("Atomic field edit differs")
            if after_feature["path"] != before_feature["path"] or after_feature["custom_icon"] != before_feature["custom_icon"]:
                raise RuntimeError("Entry identity/location/icon changed")
            if after_feature["tags"] != (before_feature["tags"] if args.remove_standard_fields else "synthetic-atomic") or after_feature["attachment_names"] != (before_feature["attachment_names"] if args.remove_standard_fields else ["added.bin", "empty.bin"]):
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
                          "standard_fields_removed": args.remove_standard_fields,
                          "keepass_full_standard_removal_comparison": "passed" if args.remove_standard_fields else "not_checked",
                          "permission_failure_lock_and_recovery": "passed", "keepassxc_current_attachment_bytes": "not_checked" if args.remove_standard_fields else "passed",
                          "history_xml_and_original_semantics": "passed"})
    print(json.dumps({"synthetic_only": True, "cases": cases,
                      "limits": (["No GUI/App Sandbox proof", "XC exports missing standard fields as empty fields"]
                                 if args.remove_standard_fields else ["No GUI/App Sandbox proof", "No new independent history-only binary byte proof"])}))


if __name__ == "__main__":
    main()
