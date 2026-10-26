#!/usr/bin/env python3
"""Synthetic 80-level KDBX group tree: Rust open and independent KeePassXC export."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepassxc import ROOT, checked


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    args = parser.parse_args()
    subprocess.run(
        ["cargo", "build", "--locked", "--release", "-p", "vault_kdbx",
         "--features", "dev-fixtures", "--example", "make_deep_group_fixture",
         "--example", "check_synthetic_fixture"],
        cwd=ROOT, check=True,
    )
    with tempfile.TemporaryDirectory(prefix="keeplune-deep-groups-") as directory:
        fixture = Path(directory) / "synthetic-deep.kdbx"
        checked([str(ROOT / "target/release/examples/make_deep_group_fixture"), str(fixture)])
        checked([str(ROOT / "target/release/examples/check_synthetic_fixture"), str(fixture), "0"],
                secret=b"fixture-only\n", stage="Rust opens synthetic deep group fixture")
        exported = checked([args.cli, "export", str(fixture)], secret=b"fixture-only\n",
                           stage="KeePassXC opens synthetic deep group fixture").stdout
        root = ET.fromstring(exported)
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
    print(json.dumps({"synthetic_only": True, "depth": 80, "rust_open": "passed",
                      "keepassxc_export": "passed"}))


if __name__ == "__main__":
    main()
