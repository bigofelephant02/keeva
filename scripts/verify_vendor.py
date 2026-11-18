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
    additions = {
        "src/db/types/resource_charge.rs",
        "src/db/types/structural.rs",
        "src/format/xml_db/allocation_charge.rs",
    }
    actual = {path.relative_to(VENDOR).as_posix() for path in VENDOR.rglob("*")
              if path.is_file() and "target" not in path.relative_to(VENDOR).parts and path.name != ".DS_Store"}
    if actual != set(expected) | local | additions:
        raise SystemExit("Unexpected/missing vendored codec files")
    with tempfile.TemporaryDirectory(prefix="keeplune-upstream-") as temporary:
        work = Path(temporary)
        for name in set(expected) | additions:
            target = work / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(VENDOR / name, target)
        apply = ["git", "-c", "core.autocrlf=false", "apply", "--no-index", "-p1"]
        patch = str(VENDOR / "keeplune.patch")
        result = subprocess.run([*apply, "--reverse", patch], cwd=work, capture_output=True)
        if result.returncode:
            raise SystemExit("Codec patch no longer reverses cleanly")
        reversed_files = {path.relative_to(work).as_posix() for path in work.rglob("*") if path.is_file()}
        if reversed_files != set(expected):
            raise SystemExit("Unexpected/missing files after codec reverse patch")
        for name, digest in expected.items():
            if hashlib.sha256((work / name).read_bytes()).hexdigest() != digest:
                raise SystemExit(f"Codec upstream fingerprint mismatch: {name}")
        reapplied = subprocess.run([*apply, patch], cwd=work, capture_output=True)
        if reapplied.returncode:
            raise SystemExit("Codec patch no longer applies to pinned upstream")
        reapplied_files = {path.relative_to(work).as_posix() for path in work.rglob("*") if path.is_file()}
        if reapplied_files != set(expected) | additions:
            raise SystemExit("Unexpected/missing files after codec patch replay")
        for name in set(expected) | additions:
            if (work / name).read_bytes() != (VENDOR / name).read_bytes():
                raise SystemExit(f"Reapplied codec differs from reviewed source: {name}")
    print("PASS: codec patch reconstructs pinned keepass 0.17.0 upstream and reapplies exactly")


if __name__ == "__main__":
    main()
