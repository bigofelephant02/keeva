#!/usr/bin/env python3
"""Reproducible release verification entry point (synthetic data only)."""
import argparse
import json
import os
import shlex
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EVIDENCE = ROOT / "target/release-verification.json"


def run(label, args, cwd=ROOT):
    started = time.time()
    env = dict(os.environ)
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, env=env)
    record = {"label": label, "command": [str(arg) for arg in args],
              "seconds": round(time.time() - started, 1),
              "status": "passed" if result.returncode == 0 else "failed"}
    if result.returncode != 0:
        record["exit"] = result.returncode
    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full", action="store_true", help="include Foundation and cross-client scripts")
    parser.add_argument("--keep-going", action="store_true")
    args = parser.parse_args()
    cargo = ["cargo", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))]
    steps = [
        ("fmt", cargo + ["fmt", "--all", "--", "--check"]),
        ("workspace-tests", cargo + ["test", "--workspace", "--locked"]),
        ("flutter-analyze", ["fvm", "flutter", "analyze", "--no-pub"]),
        ("flutter-tests", ["fvm", "flutter", "test", "--no-pub"]),
        ("evidence", ["python3", "scripts/verify_release_evidence.py"]),
    ]
    if args.full:
        steps += [
            ("clippy", cargo + ["clippy", "--workspace", "--all-targets", "--all-features", "--locked", "--", "-D", "warnings"]),
            ("foundation", ["python3", "scripts/verify_foundation.py"]),
        ]
    records = []
    for label, command in steps:
        cwd = ROOT / "apps/desktop" if label.startswith("flutter-") else ROOT
        record = run(label, command, cwd=cwd)
        records.append(record)
        print(json.dumps(record), flush=True)
        if record["status"] == "failed" and not args.keep_going:
            break
    output = {"synthetic_only": True, "full": args.full,
              "steps": records, "passed": all(r["status"] == "passed" for r in records)}
    EVIDENCE.write_text(json.dumps(output, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps({"evidence": str(EVIDENCE), "passed": output["passed"]}))
    raise SystemExit(0 if output["passed"] else 1)

if __name__ == "__main__":
    main()
