#!/usr/bin/env python3
"""KeePassXC-originated rich 4.1 -> Rust product edit -> KeePassXC reopen.

Only disposable synthetic fixtures. The probe edits one entry through the
product-like staged-field codec and checks that independently imported TOTP,
tags, protected fields, attachments, history and deleted-object metadata are
not silently lost. Diagnostics contain structural paths, never values.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import base64
import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepassxc import ROOT, checked
from verify_preservation import (
    PASSWORD,
    algorithm_parameters,
    attachment_pool,
    changed_paths,
    normalize,
    rich_xml,
)
from verify_edited_preservation import expected_edit


def entry_map(xml):
    root = ET.fromstring(xml)
    entries = {}
    for entry in root.findall(".//Group/Entry"):
        entries[entry.findtext("UUID")] = entry
    return root, entries


def feature_snapshot(xml):
    root = ET.fromstring(xml)
    target = min(
        root.findall(".//Group/Entry"),
        key=lambda entry: base64.b64decode(entry.findtext("UUID")),
    )
    custom = next(
        field
        for field in target.findall("String")
        if field.findtext("Key") == "Synthetic protected custom"
    )
    otp = [
        (entry.findtext("UUID"), field.findtext("Value"))
        for entry in root.findall(".//Group/Entry")
        for field in entry.findall("String")
        if field.findtext("Key") == "otp"
    ]
    if len(otp) != 1:
        raise RuntimeError("Synthetic TOTP URI missing or ambiguous")
    return {
        "target_uuid_sha256": hashlib.sha256(
            (target.findtext("UUID") or "").encode()
        ).hexdigest(),
        "otp_entry_uuid": otp[0][0],
        "otp_uri_sha256": hashlib.sha256(otp[0][1].encode()).hexdigest(),
        "group_tags": root.findtext("Root/Group/Tags"),
        "entry_tags": [
            entry.findtext("Tags") for entry in root.findall(".//Group/Entry")
        ],
        "protected_custom_value_sha256": hashlib.sha256(
            (custom.findtext("Value") or "").encode()
        ).hexdigest(),
        "protected_custom_flag": custom.find("Value").get("ProtectInMemory"),
        "password_protected": (
            next(
                field
                for field in target.findall("String")
                if field.findtext("Key") == "Password"
            )
            .find("Value")
            .get("ProtectInMemory")
        ),
        "custom_icon_name": root.findtext("Meta/CustomIcons/Icon/Name"),
        "deleted_object_uuid": root.findtext(
            "Root/DeletedObjects/DeletedObject/UUID"
        ),
        "history_count": len(target.findall("History/Entry")),
        "entry_count": len(root.findall(".//Group/Entry")),
    }


def assert_features(before, after, *, expect_new_history):
    if before["entry_count"] != 2 or after["entry_count"] != 2:
        raise RuntimeError("Synthetic entry cardinality changed")
    for name in [
        "target_uuid_sha256",
        "otp_entry_uuid",
        "otp_uri_sha256",
        "group_tags",
        "entry_tags",
        "protected_custom_value_sha256",
        "protected_custom_flag",
        "password_protected",
        "custom_icon_name",
        "deleted_object_uuid",
    ]:
        if before[name] != after[name]:
            raise RuntimeError("Independent client feature changed: " + name)
    if after["history_count"] != before["history_count"] + expect_new_history:
        raise RuntimeError("Synthetic history count differs")


def edited_fields(xml, uuid):
    root = ET.fromstring(xml)
    target = next(
        entry for entry in root.findall(".//Group/Entry") if entry.findtext("UUID") == uuid
    )
    return {
        field.findtext("Key"): field.findtext("Value") for field in target.findall("String")
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--cli",
        default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli",
    )
    args = parser.parse_args()
    cli = args.cli
    cargo = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
    subprocess.run(
        [
            "cargo",
            "build",
            *cargo,
            "--locked",
            "-p",
            "vault_storage",
            "-p",
            "vault_kdbx",
            "--features",
            "vault_storage/dev-fixtures,vault_kdbx/dev-fixtures,vault_storage/local-write",
            "--examples",
            "--release",
        ],
        cwd=ROOT,
        check=True,
    )
    with tempfile.TemporaryDirectory(prefix="keeplune-xc-edit-") as temporary:
        work = Path(temporary)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        seed = work / "seed.kdbx"
        checked([str(ROOT / "target/release/examples/make_fixture"), str(seed)])
        exported = checked([cli, "export", str(seed)], secret=PASSWORD).stdout
        xml = work / "synthetic.xml"
        xml.write_bytes(rich_xml(exported))
        base = work / "input.kdbx"
        calibration = []
        for attempt in range(8):
            candidate = work / f"import-{attempt}.kdbx"
            checked(
                [cli, "import", "-p", "-t", "100", str(xml), str(candidate)],
                secret=PASSWORD * 2,
                stage="rich XML import",
            )
            _, parameters = algorithm_parameters(candidate.read_bytes())
            rounds = int.from_bytes(parameters[b"R"], "little")
            accepted = 0 < rounds <= 20_000_000
            calibration.append(
                {"attempt": attempt, "aes_rounds": rounds, "accepted": accepted}
            )
            if accepted:
                shutil.copyfile(candidate, base)
                break
        else:
            raise RuntimeError(
                "KeePassXC fixture calibration exceeded the bounded AES budget"
            )
        original = base.read_bytes()
        if struct.unpack_from("<I", original, 8)[0] != 0x00040001:
            raise RuntimeError("KeePassXC fixture is not KDBX 4.1")
        before_xml = checked([cli, "export", str(base)], secret=PASSWORD).stdout
        before_features = feature_snapshot(before_xml)
        target_uuid = min(
            ET.fromstring(before_xml).findall(".//Group/Entry"),
            key=lambda entry: base64.b64decode(entry.findtext("UUID")),
        ).findtext("UUID")
        before_pool = attachment_pool(cli, base, before_xml, work)

        case = work / "case"
        case.mkdir()
        (case / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        shutil.copyfile(base, case / "input.kdbx")
        checked(
            [
                str(ROOT / "target/release/examples/edit_synthetic_fixture"),
                str(case),
                "password",
                "--staged-fields",
            ],
            stage="product staged-field edit on KeePassXC fixture",
        )
        output = case / "rust-edited.kdbx"
        after_xml = checked(
            [cli, "export", str(output)], secret=PASSWORD, stage="KeePassXC reopens Rust edit"
        ).stdout
        after_features = feature_snapshot(after_xml)
        assert_features(before_features, after_features, expect_new_history=True)

        fields = edited_fields(after_xml, target_uuid)
        expected_values = {
            "Title": "SYNTHETIC_EDITED_TITLE",
            "UserName": "SYNTHETIC_EDITED_USERNAME",
            "Password": "SYNTHETIC_EDITED_PASSWORD",
            "URL": "https://synthetic.invalid/edited",
            "Notes": "合成修改\n第二行",
            "Synthetic edit custom": "SYNTHETIC_EDITED_CUSTOM",
        }
        for name, value in expected_values.items():
            if fields.get(name) != value:
                raise RuntimeError("Edited field missing after reopen: " + name)

        after_pool = attachment_pool(cli, output, after_xml, case)
        expected = expected_edit(before_xml, after_xml, full_fields=True)
        differences = changed_paths(
            normalize(expected, before_pool), normalize(after_xml, after_pool)
        )
        if differences:
            raise RuntimeError(
                "Independent edited semantic comparison failed: "
                + ", ".join(sorted(set(differences))[:8])
            )
        checked(
            [str(ROOT / "target/release/examples/check_synthetic_fixture"), str(output), "2"],
            secret=PASSWORD,
            stage="Core reopens edited KeePassXC fixture",
        )
        if (case / "input.kdbx").read_bytes() != original:
            raise RuntimeError("Synthetic source changed")
        print(
            json.dumps(
                {
                    "synthetic_only": True,
                    "client": "KeePassXC",
                    "client_version": checked([cli, "--version"]).stdout.decode().strip(),
                    "source_version": "4.1",
                    "source_unchanged": True,
                    "initial_calibration": calibration,
                    "edited_entry_fields": sorted(expected_values),
                    "preserved": [
                        "otp_entry_uuid",
                        "otp_uri_sha256",
                        "group_tags",
                        "entry_tags",
                        "protected_custom_value_and_flag",
                        "protected_password_flag",
                        "custom_icon",
                        "deleted_object",
                        "attachment_bytes",
                        "history_count_and_order",
                    ],
                    "independent_reopen_and_semantic_comparison": "passed",
                    "core_bounded_reopen": "passed",
                    "limits": [
                        "One synthetic AES-AES password fixture",
                        "TOTP storage preserved, not code generation",
                        "Unknown extensions remain covered by the refusal probe",
                    ],
                },
                ensure_ascii=False,
            )
        )


if __name__ == "__main__":
    main()
