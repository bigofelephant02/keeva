#!/usr/bin/env python3
"""Build the macOS Release bundle, archive it, and record a checksum manifest."""
import argparse
import hashlib
import json
import os
import re
import stat
import subprocess
import time
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "apps/desktop/build/macos/Build/Products/Release/Keelune.app"
OUT = ROOT / "target/release-artifacts"


def plist(key):
    return subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Print :{key}",
                           str(APP / "Contents/Info.plist")],
                          capture_output=True, text=True, check=True).stdout.strip()


ARCHIVE_PATTERN = re.compile(r"(?:Keelune|Keeplune)-(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-(0|[1-9][0-9]*)\.zip")


def archive_key(name):
    match = ARCHIVE_PATTERN.fullmatch(name)
    return tuple(map(int, match.groups())) if match else None


def regular_file(path):
    try:
        return stat.S_ISREG(path.lstat().st_mode)
    except FileNotFoundError:
        return False


def prepare_output(root):
    output = root / "target/release-artifacts"
    # Reject symlink parents too, before creating or inspecting any output files.
    if output.is_symlink() or output.resolve() != root.resolve() / "target/release-artifacts":
        raise ValueError("Release artifact directory must not use symlinks")
    output.mkdir(parents=True, exist_ok=True)
    if (output / "manifest.json").is_symlink():
        raise ValueError("Release manifest must not be a symlink")
    return output


def prune_artifacts(root=ROOT):
    output = root / "target/release-artifacts"
    if output.is_symlink() or output.resolve() != root.resolve() / "target/release-artifacts" or not output.is_dir():
        raise ValueError("Release artifact directory is missing or uses symlinks")
    manifest_path = output / "manifest.json"
    if not regular_file(manifest_path):
        raise ValueError("A regular successful release manifest is required")
    manifest = json.loads(manifest_path.read_text())
    version, build = manifest.get("version"), manifest.get("build")
    product = manifest.get("product")
    name = f"{product}-{version}-{build}.zip"
    if (product not in ("Keelune", "Keeplune") or manifest.get("signature_verified") is not True
            or archive_key(name) is None
            or manifest.get("archive") != f"target/release-artifacts/{name}"):
        raise ValueError("Manifest does not identify an owned signed release archive")
    current = output / name
    if not regular_file(current):
        raise ValueError("Current release archive must be a regular file")
    if (manifest.get("sha256") != hashlib.sha256(current.read_bytes()).hexdigest()
            or manifest.get("archive_bytes") != current.stat().st_size):
        raise ValueError("Current release archive does not match its manifest")
    candidates = sorted((p for p in output.iterdir() if archive_key(p.name) is not None
                         and regular_file(p) and p != current), key=lambda p: archive_key(p.name), reverse=True)
    removed = []
    for path in candidates[1:]:
        # Do not follow a link if an entry was replaced after enumeration.
        if regular_file(path):
            path.unlink()
            removed.append(path.name)
    return {"current": current.name, "previous": candidates[0].name if candidates else None,
            "removed": removed}


def validate_archive_target(archive):
    if archive.is_symlink() or (archive.exists() and not regular_file(archive)):
        raise ValueError("Release archive target must be absent or a regular file")


def package_release(root, app, version, build, identifier):
    output = prepare_output(root)
    if archive_key(f"Keelune-{version}-{build}.zip") is None:
        raise ValueError("Release version/build must use the owned numeric archive format")
    archive = output / f"Keelune-{version}-{build}.zip"
    validate_archive_target(archive)
    signature = subprocess.run(["codesign", "--verify", "--strict", "--deep", str(app)],
                               capture_output=True, text=True)
    if signature.returncode != 0:
        raise SystemExit("Release bundle failed codesign verification")
    entitlements = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(app)],
                                  capture_output=True, text=True).stdout
    signing = subprocess.run(["codesign", "-dv", "--verbose=2", str(app)],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False).stdout
    descriptor, temporary_name = tempfile.mkstemp(prefix=".Keelune-package-", suffix=".zip", dir=output)
    os.close(descriptor)
    temporary = Path(temporary_name)
    try:
        subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent",
                        str(app), str(temporary)], check=True)
        digest = hashlib.sha256(temporary.read_bytes()).hexdigest()
        archive_bytes = temporary.stat().st_size
        validate_archive_target(archive)
        os.replace(temporary, archive)
    finally:
        temporary.unlink(missing_ok=True)
    manifest = {
        "product": "Keelune",
        "version": version,
        "build": build,
        "bundle_identifier": identifier,
        "archive": str(archive.relative_to(root)),
        "archive_bytes": archive_bytes,
        "sha256": digest,
        "signature_verified": True,
        "signing": "ad-hoc" if "adhoc" in signing else "unknown",
        "sandbox": "app-sandbox" in entitlements and "network" not in entitlements,
        "created_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }
    descriptor, manifest_name = tempfile.mkstemp(prefix=".Keelune-manifest-", dir=output)
    manifest_temporary = Path(manifest_name)
    try:
        with os.fdopen(descriptor, "w") as stream:
            stream.write(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
        os.replace(manifest_temporary, output / "manifest.json")
    finally:
        manifest_temporary.unlink(missing_ok=True)
    prune_artifacts(root)
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prune-only", action="store_true", help="validate the existing signed manifest and retain two owned zip archives without building")
    args = parser.parse_args()
    if args.prune_only:
        print(json.dumps(prune_artifacts()))
        return
    prepare_output(ROOT)
    env = dict(os.environ)
    env.setdefault("KEEPLUNE_CARGO_ARGS", "--config config/cargo-china.toml")
    subprocess.run(["python3", "scripts/run_macos.py", "--build-only"], cwd=ROOT,
                   env=env, check=True)
    version = plist("CFBundleShortVersionString")
    build = plist("CFBundleVersion")
    identifier = plist("CFBundleIdentifier")
    manifest = package_release(ROOT, APP, version, build, identifier)
    print(json.dumps(manifest))


if __name__ == "__main__":
    main()
