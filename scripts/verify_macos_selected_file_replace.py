#!/usr/bin/env python3
"""Exercise single-file replacement in a signed macOS sandbox using only synthetic KDBX files."""

import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]
SECRET = b"selected-file-fixture-only\n"
EXECUTABLE = "KeeluneSelectedFileProbe"
LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"


def checked(*args, input=None):
    subprocess.run(args, input=input, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, check=True)


def receipts(path):
    if not path.exists():
        return []
    data = path.read_text()
    return [json.loads(line) for line in data.splitlines(keepends=True) if line.endswith("\n")]


def process_is_probe(pid, executable):
    actual = subprocess.run(["ps", "-p", str(pid), "-o", "comm="],
                            capture_output=True, text=True)
    return actual.returncode == 0 and actual.stdout.strip() == str(executable)


def run_case(work, bundle, cli, mode, initial, candidate, external):
    target = work / "synthetic-target.kdbx"
    target.unlink(missing_ok=True)
    shutil.copyfile(initial, target)
    report = work / f"{mode}.jsonl"
    launched = subprocess.Popen(["open", "-W", "-g", "-n", "-a", str(bundle),
        "--stdout", str(report), "--stderr", str(work / f"{mode}.stderr"),
        str(target), "--args", mode])
    if mode == "conflict":
        deadline = time.monotonic() + 20
        witness = None
        while time.monotonic() < deadline and launched.poll() is None:
            witness = next((entry for entry in receipts(report) if entry.get("observed")), None)
            if witness is not None:
                break
            time.sleep(0.05)
        if witness is None or not process_is_probe(witness["pid"], bundle / "Contents/MacOS" / EXECUTABLE):
            raise RuntimeError("Sandbox probe did not reach its observation fence")
        # Replace the synthetic path while the probe is suspended, preserving
        # the test's deterministic distinction between observation and publish.
        staged_external = work / "external-edit.kdbx"
        shutil.copyfile(external, staged_external)
        os.replace(staged_external, target)
        os.kill(witness["pid"], signal.SIGCONT)
    launched.wait(timeout=25)
    entries = receipts(report)
    expected_report, expected_file = {
        "normal": ({"parent_denied": True, "replaced": True}, candidate),
        "bookmark": ({"parent_denied": True, "replaced": True}, candidate),
        "conflict": ({"parent_denied": True, "conflict": True}, external),
        "revoked": ({"parent_denied": True, "revoked": True}, initial),
        "before-replace": ({"interrupted": "before"}, initial),
        "after-replace": ({"interrupted": "after"}, candidate),
    }[mode]
    if not entries or entries[-1] != expected_report or target.read_bytes() != expected_file.read_bytes():
        raise RuntimeError(f"Unexpected {mode} outcome: {entries}")
    checked(cli, "db-info", "-q", str(target), input=SECRET)
    return {"expected_ciphertext": True, "independent_reopen": True, **expected_report}

def cold_reopen(work, bundle, label):
    report = work / f"{label}.jsonl"
    subprocess.run(["open", "-W", "-g", "-n", "-a", str(bundle),
        "--stdout", str(report), "--stderr", str(work / f"{label}.stderr"),
        "--args", "cold-reopen"], check=True, timeout=25)
    entries = receipts(report)
    if len(entries) != 1:
        raise RuntimeError(f"Unexpected {label} outcome: {entries}")
    return entries[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--keepassxc", default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    args = parser.parse_args()
    root = ROOT / "target/ui-acceptance"
    root.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="selected-file-replace-", dir=root)).resolve()
    bundle = work / f"{EXECUTABLE}.app"
    contents = bundle / "Contents"
    executable = contents / "MacOS" / EXECUTABLE
    resources = contents / "Resources"
    executable.parent.mkdir(parents=True)
    resources.mkdir()
    initial, external = work / "initial.kdbx", work / "external.kdbx"
    candidate = resources / "candidate.kdbx"
    try:
        checked(args.keepassxc, "db-create", "-q", "--set-password", str(initial), input=SECRET * 2)
        for path, marker in [(candidate, "Probe candidate"), (external, "Probe external edit")]:
            shutil.copyfile(initial, path)
            checked(args.keepassxc, "add", "-q", str(path), marker, input=SECRET)
        (resources / "probe-root.txt").write_text(str(work))
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": EXECUTABLE,
            "CFBundleIdentifier": "dev.keelune.selected-file-replace-probe",
            "CFBundleName": EXECUTABLE,
            "CFBundlePackageType": "APPL",
            "CFBundleDocumentTypes": [{"CFBundleTypeName": "Synthetic KDBX",
                "CFBundleTypeExtensions": ["kdbx"], "CFBundleTypeRole": "Editor",
                "LSHandlerRank": "None"}],
            "LSBackgroundOnly": True,
        }))
        entitlements = work / "probe.entitlements"
        entitlements.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True,
            "com.apple.security.files.user-selected.read-write": True,
            "com.apple.security.files.bookmarks.app-scope": True}))
        subprocess.run(["swiftc", "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FileAccess.swift"), str(ROOT / "native/apple/SelectedVaultReplacement.swift"),
            str(ROOT / "native/apple/RecoveryWorkspace.swift"), str(ROOT / "native/apple/WriteDirectoryAccess.swift"),
            str(ROOT / "foundation/harness/selected_file_replace_probe.swift"), "-o", str(executable)], check=True)
        checked("codesign", "--force", "--sign", "-", "--entitlements", str(entitlements), str(bundle))
        checked("codesign", "--verify", "--strict", str(bundle))
        results = {mode: run_case(work, bundle, args.keepassxc, mode, initial, candidate, external)
                   for mode in ("normal", "conflict", "revoked", "before-replace", "after-replace")}
        results["cold-reopen-after-interruption"] = cold_reopen(work, bundle, "cold-reopen-after-interruption")
        results["after-replace-read-only"] = run_case(work, bundle, args.keepassxc,
            "after-replace", initial, candidate, external)
        (work / "synthetic-target.kdbx").chmod(0o400)
        results["cold-reopen-read-only"] = cold_reopen(work, bundle, "cold-reopen-read-only")
        results["bookmark"] = run_case(work, bundle, args.keepassxc, "bookmark", initial, candidate, external)
        results["cold-reopen"] = cold_reopen(work, bundle, "cold-reopen")
        (work / "results.json").write_text(json.dumps(results, indent=2) + "\n")
        for key, writable, renewed in [("cold-reopen", True, False),
                ("cold-reopen-after-interruption", True, True), ("cold-reopen-read-only", False, True)]:
            if results[key] != {"cold_reopen": True, "writable": writable, "renewed": renewed}:
                raise RuntimeError(f"Saved location did not restore the expected access in {key}")
        print(f"Synthetic sandbox cases passed. Evidence: {work / 'results.json'}")
    finally:
        # Leave fixture files and receipts available for investigation.
        subprocess.run([LSREGISTER, "-u", str(bundle)], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL)
        if bundle.exists():
            shutil.move(str(bundle), Path.home() / ".Trash" / f"{work.name}-{bundle.name}")


if __name__ == "__main__":
    main()
