#!/usr/bin/env python3
"""Prepare/launch/collect an ad-hoc signed App Sandbox synthetic bookmark test.

The select phase shows a real NSOpenPanel. Choose only the generated synthetic.kdbx.
The restore phase is a separate app launch and uses only its saved read-only bookmark.
No Developer ID identity, Keychain secrets or real user databases are used.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import uuid

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / "target/mac-file-grant"
BUNDLE_ID = "dev.keeplune.foundation.filegrant"
APP = WORK / "Keelune File Grant Harness.app"
STATE = WORK / "state.json"


def run(args):
    subprocess.run([str(arg) for arg in args], cwd=ROOT, check=True)


def prepare():
    WORK.mkdir(parents=True, exist_ok=True)
    cargo = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
    run(["cargo", "build", *cargo, "--locked", "-p", "vault_native", "--release"])
    run(["cargo", "build", *cargo, "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures", "--example", "make_fixture", "--release"])
    executable = APP / "Contents/MacOS/FileGrantHarness"
    executable.parent.mkdir(parents=True, exist_ok=True)
    run(["swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library", ROOT / "native/apple/FileAccess.swift", ROOT / "foundation/harness/file_grant_app.swift", "-I", ROOT / "crates/vault_native/include", ROOT / "target/release/libvault_native.a", "-o", executable])
    info = {"CFBundleIdentifier": BUNDLE_ID, "CFBundleName": "Keelune File Grant Harness", "CFBundleExecutable": "FileGrantHarness", "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "CFBundleShortVersionString": "0.1", "NSHighResolutionCapable": True}
    (APP / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    entitlements = WORK / "entitlements.plist"
    entitlements.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True, "com.apple.security.files.user-selected.read-only": True, "com.apple.security.files.bookmarks.app-scope": True}))
    run(["codesign", "--force", "--sign", "-", "--entitlements", entitlements, "--identifier", BUNDLE_ID, APP])
    run(["codesign", "--verify", "--strict", APP])
    run_id = str(uuid.uuid4())
    fixture = WORK / "fixtures" / run_id / "synthetic.kdbx"
    fixture.parent.mkdir(parents=True, mode=0o700)
    run([ROOT / "target/release/examples/make_fixture", fixture])
    state = {"run_id": run_id, "fixture": str(fixture), "sha256": hashlib.sha256(fixture.read_bytes()).hexdigest()}
    STATE.write_text(json.dumps(state, indent=2) + "\n")
    print(json.dumps({"prepared": True, "app": str(APP), "synthetic_fixture": str(fixture), "signing": "ad-hoc; App Sandbox/read-only selection/app-scope bookmarks"}))


def state():
    result = json.loads(STATE.read_text())
    if hashlib.sha256(Path(result["fixture"]).read_bytes()).hexdigest() != result["sha256"]:
        raise SystemExit("Synthetic fixture changed")
    return result


def collect():
    saved = state()
    directories = [Path.home() / f"Library/Containers/{BUNDLE_ID}/Data/Library/Application Support/KeepluneFileGrantHarness", Path.home() / "Library/Application Support/KeepluneFileGrantHarness"]
    results = {}
    for phase in ["select", "restore"]:
        for directory in directories:
            result = directory / (saved["run_id"] + "-" + phase + ".json")
            if result.exists():
                results[phase] = json.loads(result.read_text())
                break
    if set(results) != {"select", "restore"}:
        print(json.dumps({"status": "incomplete", "results": results}))
        raise SystemExit(1)
    passed = all(report.get("passed") and report.get("outside_read_denied_before_grant") for report in results.values())
    evidence = {"status": "passed" if passed else "failed", "synthetic": True, "fixture_sha256": saved["sha256"], "source_unchanged": True, "signing": "ad-hoc signed App Sandbox acceptance app, not Developer ID or Credential Provider", "results": results}
    (WORK / "evidence.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print(json.dumps(evidence))
    if not passed:
        raise SystemExit(1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=["prepare", "select", "restore", "collect"])
    args = parser.parse_args()
    if args.phase == "prepare":
        prepare()
    elif args.phase == "collect":
        collect()
    else:
        saved = state()
        run(["open", "-W", "-n", APP, "--args", args.phase, saved["fixture"], saved["run_id"], saved["sha256"]])


if __name__ == "__main__":
    main()
