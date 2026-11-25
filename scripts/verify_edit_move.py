#!/usr/bin/env python3
"""Synthetic rich 4.1 field edit + group move -> independent KeePassXC reopen.

Only temporary synthetic fixtures and fixed development credentials. The probe
uses the product-shaped staged edit path, verifies one history snapshot, the new
parent, preserved rich content and an unchanged source.
"""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET

import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap

from verify_keepassxc import ROOT, checked
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments


def parent_path(xml, entry_uuid):
    root = ET.fromstring(xml)

    def visit(group, path):
        names = path + [group.findtext("Name")]
        for entry in group.findall("Entry"):
            if entry.findtext("UUID") == entry_uuid:
                return names
        for child in group.findall("Group"):
            found = visit(child, names)
            if found is not None:
                return found
        return None

    return visit(root.find("Root/Group"), [])


def feature_snapshot(xml, entry_uuid):
    root = ET.fromstring(xml)
    entry = next(e for e in root.findall(".//Group/Entry") if e.findtext("UUID") == entry_uuid)
    fields = {f.findtext("Key"): f.findtext("Value") for f in entry.findall("String")}
    return {
        "path": parent_path(xml, entry_uuid),
        "fields": fields,
        "history": len(entry.findall("History/Entry")),
        "tags": entry.findtext("Tags"),
        "protected": {
            f.findtext("Key"): f.find("Value").get("ProtectInMemory")
            for f in entry.findall("String")
        },
        "attachment_names": sorted(b.findtext("Key") for b in entry.findall("Binary")),
        "custom_icon": entry.findtext("CustomIconUUID"),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default=XC)
    parser.add_argument("--tags", action="store_true", help="also replace entry tags in the same edit")
    parser.add_argument("--totp", action="store_true", help="also add a protected otp URI in the same edit")
    args = parser.parse_args()
    cli = args.cli
    cargo = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
    subprocess.run(
        [
            "cargo", "build", *cargo, "--locked", "-p", "vault_storage", "-p", "vault_kdbx",
            "--features", "vault_storage/dev-fixtures,vault_kdbx/dev-fixtures,vault_storage/local-write",
            "--examples", "--release",
        ],
        cwd=ROOT,
        check=True,
    )
    with tempfile.TemporaryDirectory(prefix="keeplune-edit-move-") as temporary:
        work = Path(temporary)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        checked([str(SDK), str(DLL), "create-fields", str(work), "aes-aes", "password"],
                stage="KeePass creates rich synthetic input")
        source = work / "input.kdbx"
        original = source.read_bytes()
        secret, auth, _ = authentication("password", work)
        before_xml = xc_export(XC, source, auth, secret)
        target = next(
            entry.findtext("UUID")
            for entry in ET.fromstring(before_xml).findall(".//Group/Entry")
            if (parent_path(before_xml, entry.findtext("UUID")) or [])[-1:] == ["Nested 合成"]
        )
        before = feature_snapshot(before_xml, target)
        before_pool = xc_attachments(source, before_xml, auth, secret, work)
        checked([str(ROOT / "target/release/examples/edit_synthetic_fixture"), str(work),
                 "password",
                 "--staged-fields-group-tags" if args.tags else "--staged-fields-group-totp" if args.totp else "--staged-fields-group"],
                stage="product-shaped field edit plus group move")
        output = work / "rust-edited.kdbx"
        after_xml = xc_export(XC, output, auth, secret)
        after = feature_snapshot(after_xml, target)
        expected = {
            "Title": "SYNTHETIC_EDITED_TITLE",
            "UserName": "SYNTHETIC_EDITED_USERNAME",
            "Password": "SYNTHETIC_EDITED_PASSWORD",
            "URL": "https://synthetic.invalid/edited",
            "Notes": "合成修改\n第二行",
            "Synthetic edit custom": "SYNTHETIC_EDITED_CUSTOM",
        }
        if args.totp:
            expected["otp"] = "otpauth://totp/Synthetic:edit?secret=JBSWY3DPEHPK3PXP&algorithm=SHA256&digits=8&period=30"
        for name, value in expected.items():
            if after["fields"].get(name) != value:
                raise RuntimeError("edited field missing after independent reopen: " + name)
        if args.totp and after["protected"].get("otp") != "True":
            raise RuntimeError("TOTP field was not stored protected")
        if after["path"] != [""]:
            raise RuntimeError("edited entry did not move to the root group")
        if before["path"] == after["path"]:
            raise RuntimeError("edited entry parent did not change")
        if after["history"] != before["history"] + 1:
            raise RuntimeError("edit and move did not produce exactly one history snapshot")
        if args.tags:
            if set(after["tags"].replace(";", ",").split(",")) != {"synthetic-edited", "合成"}:
                raise RuntimeError("replacement tags were not preserved")
        else:
            for name in ["tags", "attachment_names", "custom_icon"]:
                if before[name] != after[name]:
                    raise RuntimeError("rich entry feature changed: " + name)
        for field in ["Password", "Synthetic protected"]:
            if after["protected"].get(field) != "True":
                raise RuntimeError("protected field lost its protection: " + field)
        xc_attachments(output, after_xml, auth, secret, work)
        checked([str(ROOT / "target/release/examples/check_synthetic_fixture"), str(output), "2"],
                secret=secret, stage="Core reopens edited and moved output")
        if source.read_bytes() != original:
            raise RuntimeError("synthetic source changed")
        print(json.dumps({
            "synthetic_only": True,
            "client": "KeePassXC",
            "client_version": checked([cli, "--version"]).stdout.decode().strip(),
            "source_unchanged": True,
            "target_path_before": before["path"],
            "target_path_after": after["path"],
            "history_before": before["history"],
            "history_after": after["history"],
            "edited_fields": sorted(expected),
            "preserved": ["tags" if args.tags else "original tags", "protection", "attachment names/bytes", "custom icon"],
            "single_history_snapshot": True,
            "independent_reopen": "passed",
            "core_bounded_reopen": "passed",
        }, ensure_ascii=False))


if __name__ == "__main__":
    main()
