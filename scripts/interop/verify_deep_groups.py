#!/usr/bin/env python3
"""Synthetic 80-level KDBX group tree: Rust open and independent KeePassXC export."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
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
from verify_preservation import algorithm_parameters


def assert_deep_path(xml):
    root = ET.fromstring(xml)
    group = root.find("Root/Group")
    if group is None:
        raise RuntimeError("KeePassXC export has no root group")
    levels = 0
    while (child := group.find("Group")) is not None:
        levels += 1
        if child.findtext("Name") != f"Synthetic depth {levels}":
            raise RuntimeError(f"group path changed at depth {levels}")
        group = child
    if levels != 80:
        raise RuntimeError(f"expected 80 nested groups, got {levels}")


def group_signature(xml):
    group = ET.fromstring(xml).find("Root/Group")
    if group is None:
        raise RuntimeError("KeePassXC export has no root group")

    def signature(node):
        return (node.findtext("Name"), node.findtext("Tags"), len(node.findall("Entry")),
                tuple(signature(child) for child in node.findall("Group")))

    return signature(group)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    args = parser.parse_args()
    subprocess.run(
        ["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")), "--locked", "--release", "-p", "vault_kdbx",
         "--features", "dev-fixtures", "--example", "make_deep_group_fixture",
         "--example", "check_synthetic_fixture", "--example", "roundtrip_synthetic_fixture"],
        cwd=ROOT, check=True,
    )
    with tempfile.TemporaryDirectory(prefix="keeplune-deep-groups-") as directory:
        fixture = Path(directory) / "synthetic-deep.kdbx"
        checked([str(ROOT / "target/release/examples/make_deep_group_fixture"), str(fixture)])
        checked([str(ROOT / "target/release/examples/check_synthetic_fixture"), str(fixture), "0"],
                secret=b"fixture-only\n", stage="Rust opens synthetic deep group fixture")
        exported = checked([args.cli, "export", str(fixture)], secret=b"fixture-only\n",
                           stage="KeePassXC opens synthetic deep group fixture").stdout
        assert_deep_path(exported)
        work = Path(directory) / "xc-roundtrip"
        work.mkdir()
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        xml = work / "synthetic.xml"
        # KeePassXC import otherwise selects legacy KDBX 3.1 for a tree with
        # no entries. A group tag requires the 4.1 feature set under test.
        imported_xml = ET.fromstring(exported)
        ET.SubElement(imported_xml.find("Root/Group"), "Tags").text = "synthetic;deep"
        xml.write_bytes(ET.tostring(imported_xml, encoding="utf-8", xml_declaration=True))
        source = work / "input.kdbx"
        for attempt in range(8):
            candidate = work / f"import-{attempt}.kdbx"
            checked([args.cli, "import", "-p", "-t", "100", str(xml), str(candidate)],
                    secret=b"fixture-only\n" * 2, stage="KeePassXC deep-group import")
            _, parameters = algorithm_parameters(candidate.read_bytes())
            rounds = int.from_bytes(parameters[b"R"], "little")
            if 0 < rounds <= 20_000_000:
                shutil.copyfile(candidate, source)
                break
        else:
            raise RuntimeError("KeePassXC calibration exceeded bounded Core admission")
        before = source.read_bytes()
        if struct.unpack_from("<I", before, 8)[0] != 0x00040001:
            raise RuntimeError("KeePassXC source is not KDBX 4.1")
        baseline = checked([args.cli, "export", str(source)], secret=b"fixture-only\n",
                           stage="KeePassXC exports independently imported deep groups").stdout
        assert_deep_path(baseline)
        if ET.fromstring(baseline).findtext("Root/Group/Tags") != "synthetic;deep":
            raise RuntimeError("KeePassXC omitted synthetic group tags")
        checked([str(ROOT / "target/release/examples/check_synthetic_fixture"), str(source), "0"],
                secret=b"fixture-only\n", stage="Rust opens KeePassXC deep-group fixture")
        checked([str(ROOT / "target/release/examples/roundtrip_synthetic_fixture"), str(work)],
                stage="Rust rewrites KeePassXC deep-group fixture")
        reopened = checked([args.cli, "export", str(work / "rust.kdbx")],
                           secret=b"fixture-only\n", stage="KeePassXC reopens Rust deep-group output").stdout
        assert_deep_path(reopened)
        if group_signature(reopened) != group_signature(baseline):
            raise RuntimeError("Rust deep-group roundtrip changed group tree or tags")
        if source.read_bytes() != before:
            raise RuntimeError("Rust deep-group roundtrip changed independent source")
    print(json.dumps({"synthetic_only": True, "depth": 80, "rust_open": "passed",
                      "keepassxc_export": "passed", "independent_source_version": "4.1",
                      "cross_client_roundtrip": "passed", "source_sha256": hashlib.sha256(before).hexdigest(),
                      "source_unchanged": True}))


if __name__ == "__main__":
    main()
