#!/usr/bin/env python3
"""Explicit online RustSec release check; not part of offline Foundation checks."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
LOCKS = ("Cargo.lock", "vendor/keepass/Cargo.lock", "foundation/fixture_bridge/Cargo.lock")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cargo-audit", required=True, type=Path)
    parser.add_argument("--database", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    tool = args.cargo_audit.resolve(strict=True)
    database = args.database.resolve()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    # A failed rerun must never leave an earlier green summary in place.
    (output / "summary.json").unlink(missing_ok=True)
    summary = []
    failed = False
    commit = None
    version = subprocess.check_output([str(tool), "--version"], text=True).strip()
    for index, relative in enumerate(LOCKS):
        lock = ROOT / relative
        before = hashlib.sha256(lock.read_bytes()).hexdigest()
        command = [str(tool), "audit", "--db", str(database), "--file", str(lock),
                   "--json", "--deny", "warnings"]
        if index:
            command.append("--no-fetch")
        result = subprocess.run(command, cwd=ROOT, capture_output=True, timeout=180)
        (output / f"scope-{index}.json").write_bytes(result.stdout)
        (output / f"scope-{index}.stderr").write_bytes(result.stderr)
        report = json.loads(result.stdout)  # Invalid/missing output must fail closed.
        db = report["database"]
        # cargo-audit omits Git metadata with --no-fetch. Verify the same local
        # checkout explicitly instead of accepting missing provenance as proof.
        database_commit = subprocess.check_output(
            ["git", "-C", str(database), "rev-parse", "HEAD"], text=True).strip()
        database_dirty = subprocess.check_output(
            ["git", "-C", str(database), "status", "--porcelain"], text=True).strip()
        settings = report["settings"]
        if commit is None:
            commit = db["last-commit"]
        clean = (result.returncode == 0 and db["advisory-count"] > 0
                 and bool(commit) and database_commit == commit and not database_dirty
                 and db["last-commit"] in (None, commit)
                 and not settings["ignore"] and not settings["target_arch"]
                 and not settings["target_os"] and settings["severity"] is None
                 and report["vulnerabilities"]["count"] == 0
                 and not report["vulnerabilities"]["list"]
                 and not any(report["warnings"].values())
                 and hashlib.sha256(lock.read_bytes()).hexdigest() == before)
        summary.append({"lockfile": relative, "sha256": before, "passed": clean,
                        "returncode": result.returncode, "database": db,
                        "verified_database_commit": database_commit})
        failed |= not clean
        print(f"{'PASS' if clean else 'FAIL'}: {relative}", flush=True)
    (output / "summary.json").write_text(json.dumps(
        {"tool": version, "scopes": summary, "passed": not failed}, indent=2) + "\n")
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
