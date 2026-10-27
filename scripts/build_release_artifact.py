#!/usr/bin/env python3
"""Build the macOS Release bundle, archive it, and record a checksum manifest."""
import hashlib
import json
import os
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "apps/desktop/build/macos/Build/Products/Release/Keeplune.app"
OUT = ROOT / "target/release-artifacts"


def plist(key):
    return subprocess.run(["/usr/libexec/PlistBuddy", "-c", f"Print :{key}",
                           str(APP / "Contents/Info.plist")],
                          capture_output=True, text=True, check=True).stdout.strip()


def main():
    env = dict(os.environ)
    env.setdefault("KEEPLUNE_CARGO_ARGS", "--config config/cargo-china.toml")
    subprocess.run(["python3", "scripts/run_macos.py", "--build-only"], cwd=ROOT,
                   env=env, check=True)
    version = plist("CFBundleShortVersionString")
    build = plist("CFBundleVersion")
    identifier = plist("CFBundleIdentifier")
    OUT.mkdir(parents=True, exist_ok=True)
    archive = OUT / f"Keeplune-{version}-{build}.zip"
    subprocess.run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent",
                    str(APP), str(archive)], check=True)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    signature = subprocess.run(["codesign", "--verify", "--strict", "--deep", str(APP)],
                               capture_output=True, text=True)
    if signature.returncode != 0:
        raise SystemExit("Release bundle failed codesign verification")
    entitlements = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(APP)],
                                  capture_output=True, text=True).stdout
    manifest = {
        "product": "Keeplune",
        "version": version,
        "build": build,
        "bundle_identifier": identifier,
        "archive": str(archive.relative_to(ROOT)),
        "archive_bytes": archive.stat().st_size,
        "sha256": digest,
        "signature_verified": True,
        "signing": "ad-hoc" if "adhoc" in subprocess.run(
            ["codesign", "-dv", "--verbose=2", str(APP)], stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, check=False).stdout else "unknown",
        "sandbox": "app-sandbox" in entitlements and "network" not in entitlements,
        "created_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }
    (OUT / "manifest.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
    print(json.dumps(manifest))


if __name__ == "__main__":
    main()
