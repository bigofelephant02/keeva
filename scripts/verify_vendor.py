#!/usr/bin/env python3
"""Verify the reviewed codec patch reconstructs the pinned upstream sources."""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
VENDOR = ROOT / "vendor/keepass"


def main():
    manifest = json.loads((VENDOR / "UPSTREAM.json").read_text())
    expected = manifest["files"]
    local = {"UPSTREAM.json", "keeplune.patch", "README.keeplune.md", "Cargo.lock"}
    additions = {"src/db/types/resource_charge.rs", "src/format/xml_db/allocation_charge.rs"}
    actual = {str(path.relative_to(VENDOR)) for path in VENDOR.rglob("*")
              if path.is_file() and "target" not in path.relative_to(VENDOR).parts and path.name != ".DS_Store"}
    if actual != set(expected) | local | additions:
        raise SystemExit("Unexpected/missing vendored codec files")
    with tempfile.TemporaryDirectory(prefix="keeplune-upstream-") as temporary:
        work = Path(temporary)
        for name in set(expected) | additions:
            target = work / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(VENDOR / name, target)
        result = subprocess.run(["patch", "--batch", "--silent", "-R", "-p1", "-i", str(VENDOR / "keeplune.patch")], cwd=work, capture_output=True)
        if result.returncode:
            raise SystemExit("Codec patch no longer reverses cleanly")
        if any((work / name).exists() for name in additions):
            raise SystemExit("Added codec source survived reverse patch")
        for name, digest in expected.items():
            if hashlib.sha256((work / name).read_bytes()).hexdigest() != digest:
                raise SystemExit(f"Codec upstream fingerprint mismatch: {name}")
    print("PASS: codec patch reconstructs pinned keepass 0.17.0 upstream files")


if __name__ == "__main__":
    main()
