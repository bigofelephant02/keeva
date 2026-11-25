#!/usr/bin/env python3
"""Exercise single-file replacement in a signed macOS sandbox using only synthetic KDBX files."""

import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
from legacy_swift_sources import LEGACY_WRITE_HEADER_ARGS, LEGACY_WRITE_TARGET
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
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

def cold_reopen(work, bundle, label, mode="cold-reopen"):
    report = work / f"{label}.jsonl"
    subprocess.run(["open", "-W", "-g", "-n", "-a", str(bundle),
        "--stdout", str(report), "--stderr", str(work / f"{label}.stderr"),
        "--args", mode], check=True, timeout=25)
    entries = receipts(report)
    if len(entries) != 1:
        raise RuntimeError(f"Unexpected {label} outcome: {entries}")
    return entries[0]

def core_case(work, bundle, cli, fixture, mode, checkpoint, cold_mode, expected_name, label):
    target = work / "synthetic-target.kdbx"
    target.unlink(missing_ok=True)
    shutil.copyfile(fixture, target)
    report = work / f"{label}.jsonl"
    subprocess.run(["open", "-W", "-g", "-n", "-a", str(bundle),
        "--stdout", str(report), "--stderr", str(work / f"{label}.stderr"),
        str(target), "--args", mode], timeout=40)
    entries = receipts(report)
    if entries != [checkpoint]:
        raise RuntimeError(f"Unexpected {mode} outcome: {entries}")
    at_checkpoint = target.read_bytes()
    original_unchanged = at_checkpoint == fixture.read_bytes()
    if original_unchanged != (mode == "core-before"):
        raise RuntimeError(f"Unexpected original-file publication at {mode}")
    reopened = cold_reopen(work, bundle, f"{label}-cold", cold_mode)
    expected = ({"draft_recovered_and_saved": True} if mode == "core-before"
                else {"published_draft_recognized": True})
    if reopened != expected:
        raise RuntimeError(f"Unexpected {mode} cold outcome: {reopened}")
    if (target.read_bytes() == at_checkpoint) != (mode != "core-before"):
        raise RuntimeError(f"Unexpected rewrite during {mode} cold reopen")
    if target.read_bytes()[8:12] != fixture.read_bytes()[8:12]:
        raise RuntimeError(f"Original KDBX version changed during {mode}")
    exported = subprocess.run([cli, "export", "-q", str(target)], input=b"fixture-only\n",
        capture_output=True, check=True).stdout
    if f"<DatabaseName>{expected_name}</DatabaseName>".encode() not in exported:
        raise RuntimeError(f"KeePassXC did not read the expected committed name in {mode}")
    return {"checkpoint": checkpoint, "cold": reopened, "independent_reopen": True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--keepassxc", default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    parser.add_argument("--archive", type=Path, default=ROOT / LEGACY_WRITE_TARGET / "release/libvault_native.a")
    parser.add_argument("--fixture-maker", type=Path, default=ROOT / "target/release/examples/make_fixture")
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
        subprocess.run(["swiftc", *LEGACY_WRITE_HEADER_ARGS, "-swift-version", "6", "-warnings-as-errors", "-parse-as-library",
            str(ROOT / "native/apple/FileAccess.swift"),
            str(ROOT / "native/apple/RecoveryWorkspace.swift"), str(ROOT / "native/apple/WriteDirectoryAccess.swift"),
            str(ROOT / "native/apple/ReadSourceBinding.swift"), str(ROOT / "native/apple/LocalWriteBinding.swift"),
            str(ROOT / "foundation/harness/selected_file_replace_probe.swift"),
            "-I", str(ROOT / "crates/vault_native/include"), str(args.archive), "-o", str(executable)], check=True)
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
        for minor, options in ((1, []), (0, ["--kdbx-4.0"])):
            fixture = work / f"rust-fixture-4.{minor}.kdbx"
            checked(str(args.fixture_maker), str(fixture), *options)
            if fixture.read_bytes()[8:12] != bytes((minor, 0, 4, 0)):
                raise RuntimeError("Synthetic fixture maker emitted the wrong KDBX version")
            for mode, checkpoint, cold, name in [
                    ("core-normal", {"two_saves": True}, "core-reopen", "Synthetic second selected-file save"),
                    ("core-before", {"interrupted": "durable-draft"}, "core-resume", "Synthetic selected-file save"),
                    ("core-after", {"interrupted": "before-bookmark-refresh"}, "core-reopen", "Synthetic selected-file save")]:
                label = mode if minor == 1 else f"{mode}-4.0"
                results[label] = core_case(
                    work, bundle, args.keepassxc, fixture, mode, checkpoint, cold, name, label)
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
