#!/usr/bin/env python3
"""Real APFS disk-full save: source stays intact and the save reports ENOSPC."""
import hashlib, json, os, shutil, subprocess, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IMAGE = "KeepluneENOSPC"

def run(args, **kwargs):
    return subprocess.run(args, cwd=ROOT, capture_output=True, **kwargs)

def main():
    cargo = os.environ.get("KEEPLUNE_CARGO_ARGS", "--config config/cargo-china.toml").split()
    build = run(["cargo", "build", *cargo, "--locked", "-p", "vault_storage",
                 "--features", "dev-fixtures,local-write,authorized-storage,recovery-store",
                 "--examples", "--release"])
    if build.returncode:
        raise SystemExit(build.stderr.decode()[-4000:])
    volume = None
    with tempfile.TemporaryDirectory(prefix="keeplune-enospc-") as temporary:
        base = Path(temporary)
        image = base / "volume.sparseimage"
        created = run(["hdiutil", "create", "-size", "40m", "-fs", "APFS",
                       "-volname", IMAGE, "-type", "SPARSE", str(image)])
        if created.returncode:
            raise SystemExit(created.stderr.decode())
        try:
            attached = run(["hdiutil", "attach", str(image), "-nobrowse", "-plist"])
            if attached.returncode:
                raise RuntimeError(attached.stderr.decode())
            volume = Path("/Volumes") / IMAGE
            work = volume / "work"
            work.mkdir(parents=True)
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            source = work / "input.kdbx"
            fixture = run(["target/release/examples/make_resource_fixture", str(source), "binary"])
            if fixture.returncode:
                raise RuntimeError(fixture.stderr.decode())
            before = hashlib.sha256(source.read_bytes()).hexdigest()
            filler = volume / "filler.bin"
            with filler.open("wb") as handle:
                while True:
                    try:
                        handle.write(b"\0" * (1024 * 1024))
                        handle.flush()
                    except OSError:
                        break
            result = run(["target/release/examples/edit_synthetic_fixture",
                          str(work), "password", "--authorized-directory"])
            after = hashlib.sha256(source.read_bytes()).hexdigest()
            if result.returncode == 0:
                raise RuntimeError("save unexpectedly succeeded with no free space")
            text = (result.stderr + result.stdout).decode(errors="replace")
            if "No space left on device" not in text and "ENOSPC" not in text:
                raise RuntimeError("save failed for an unexpected reason: " + text[-2000:])
            if before != after:
                raise RuntimeError("source database changed during ENOSPC failure")
            leftovers = sorted(
                path.name for path in work.iterdir() if path.name not in {".keeplune-interop-fixture", "input.kdbx"}
            )
            if any(name.endswith(".tmp") or ".tmp." in name for name in leftovers):
                raise RuntimeError("temporary save file left after ENOSPC: " + repr(leftovers))
            print(json.dumps({
                "synthetic_only": True,
                "filesystem": "APFS sparse image",
                "enospc_observed": True,
                "save_error": "No space left on device",
                "source_unchanged": True,
                "leftover_files": leftovers,
                "limits": ["local APFS volume, not App Sandbox", "output candidate may remain zero bytes"],
            }))
        finally:
            if volume and volume.exists():
                run(["hdiutil", "detach", str(volume), "-force"])

if __name__ == "__main__":
    main()
