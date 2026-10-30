#!/usr/bin/env python3
"""Verify the backup-location capability adapter with isolated synthetic paths.

Uses the existing qualified Native archive. Does not invoke Cargo or Flutter,
change application preferences, open a vault, or run a graphical application.
"""
import hashlib
import json
import re
import subprocess

from macos_build_environment import ROOT, macos_build_environment


def main():
    archive = ROOT / "target/local-product/release/libvault_native.a"
    if not archive.is_file() or archive.is_symlink():
        raise SystemExit("Build and qualify the formal Native archive first")
    output = ROOT / "target/local-product/backup-location-smoke"
    sources = [
        "native/apple/FileAccess.swift",
        "native/apple/WriteDirectoryAccess.swift",
        "native/apple/ReadSourceBinding.swift",
        "native/apple/RecoveryWorkspace.swift",
        "native/apple/LocalWriteBinding.swift",
        "foundation/harness/backup_location_smoke.swift",
    ]
    subprocess.run([
        "swiftc", "-swift-version", "6", "-warnings-as-errors",
        "-parse-as-library", *sources, "-I", "crates/vault_native/include",
        str(archive), "-o", str(output),
    ], cwd=ROOT, env=macos_build_environment(), check=True, timeout=120)
    def phases(stderr):
        return re.findall(r"^BACKUP_LOCATION_PHASE ([a-z-]+)$",
                          (stderr or b"").decode(errors="replace"), re.MULTILINE)

    try:
        result = subprocess.run([str(output)], cwd=ROOT, capture_output=True,
                                check=False, timeout=60)
    except subprocess.TimeoutExpired as error:
        print(json.dumps({"synthetic_only": True, "status": "timeout",
                          "completed_phase_markers": phases(error.stderr)}))
        raise SystemExit("Synthetic backup-location capability checks timed out")
    if result.returncode != 0:
        # Test diagnostics are deliberately not forwarded: only a fixed result
        # is useful here, never a bookmark, selected path or decrypted model.
        print(json.dumps({"synthetic_only": True, "status": "failed",
                          "completed_phase_markers": phases(result.stderr)}))
        raise SystemExit("Synthetic backup-location capability checks failed")
    expected = b"PASS: isolated backup location capabilities\n"
    if result.stdout != expected:
        raise SystemExit("Unexpected backup-location harness result")
    print(json.dumps({
        "synthetic_only": True,
        "platform_capability_harness": "passed",
        "phase_markers": phases(result.stderr),
        "native_archive_sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
        "sources_sha256": {
            name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
            for name in sources
        },
        "actual_app_sandbox_gui": False,
    }))


if __name__ == "__main__":
    main()
