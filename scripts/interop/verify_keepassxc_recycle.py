#!/usr/bin/env python3
"""KeePassXC trash -> Rust KDBX rewrite -> KeePassXC recycle preservation.

Uses only a temporary synthetic database and fixed development credentials.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepassxc import ROOT, checked
from verify_preservation import PASSWORD, changed_paths, normalize


def recycle_state(xml):
    root = ET.fromstring(xml)
    meta = root.find("Meta")
    root_group = root.find("Root/Group")
    if meta is None or root_group is None or meta.findtext("RecycleBinEnabled") != "True":
        raise RuntimeError("KeePassXC recycle metadata missing")
    bin_uuid = meta.findtext("RecycleBinUUID")
    groups = [group for group in root_group.findall("Group")
              if group.findtext("UUID") == bin_uuid]
    if len(groups) != 1:
        raise RuntimeError("KeePassXC recycle group missing or ambiguous")
    bin_group = groups[0]
    if len(bin_group.findall("Entry")) != 1 or len(root_group.findall("Entry")) != 1:
        raise RuntimeError("KeePassXC recycle entry cardinality changed")
    recycled = bin_group.find("Entry")
    if recycled.findtext("PreviousParentGroup") != root_group.findtext("UUID"):
        raise RuntimeError("Recycled entry lost its previous parent")
    return bin_uuid


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    args = parser.parse_args()
    subprocess.run(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
                    "--locked", "--release", "-p", "vault_kdbx", "--features", "dev-fixtures",
                    "--example", "make_fixture", "--example", "check_synthetic_fixture",
                    "--example", "roundtrip_synthetic_fixture"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(prefix="keeplune-xc-recycle-") as temporary:
        work = Path(temporary)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        source = work / "input.kdbx"
        checked([str(ROOT / "target/release/examples/make_fixture"), str(source)],
                stage="create temporary synthetic database")
        checked([args.cli, "rm", str(source), "Synthetic mail"], secret=PASSWORD,
                stage="KeePassXC moves synthetic entry to recycle bin")
        before = source.read_bytes()
        if struct.unpack_from("<I", before, 8)[0] != 0x00040001:
            raise RuntimeError("KeePassXC source is not KDBX 4.1")
        baseline = checked([args.cli, "export", str(source)], secret=PASSWORD,
                           stage="KeePassXC exports recycled synthetic database").stdout
        bin_uuid = recycle_state(baseline)
        checked([str(ROOT / "target/release/examples/check_synthetic_fixture"), str(source), "2"],
                secret=PASSWORD, stage="Rust reads KeePassXC recycle fixture")
        checked([str(ROOT / "target/release/examples/roundtrip_synthetic_fixture"), str(work)],
                stage="Rust saves KeePassXC recycle fixture to new file")
        output = work / "rust.kdbx"
        reopened = checked([args.cli, "export", str(output)], secret=PASSWORD,
                           stage="KeePassXC reopens Rust recycle output").stdout
        if recycle_state(reopened) != bin_uuid:
            raise RuntimeError("Recycle bin identity changed")
        changes = changed_paths(normalize(baseline, {}), normalize(reopened, {}))
        if changes:
            raise RuntimeError("Recycle roundtrip changed XML structure: " + ", ".join(changes))
        if source.read_bytes() != before:
            raise RuntimeError("Independent KeePassXC source was modified")
        result = {"synthetic_only": True, "independent_client": "KeePassXC",
                  "source_version": "4.1", "recycle_roundtrip": "passed",
                  "semantic_comparison": "passed", "source_unchanged": True,
                  "source_sha256": hashlib.sha256(before).hexdigest()}
        print(json.dumps(result))


if __name__ == "__main__":
    main()
