#!/usr/bin/env python3
"""Prepare isolated, checksum-pinned independent KeePass test tooling in target/.

Downloads only. No system installation, PATH edits or product dependency changes.
The .NET SDK is not executed by this script; the harness must be built separately.
"""
from concurrent.futures import ThreadPoolExecutor
import hashlib
from pathlib import Path
import tarfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "target/interop-tools"
SDK_URL = "https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.401/dotnet-sdk-10.0.401-osx-arm64.tar.gz"
SDK_SIZE = 230753980
SDK_SHA512 = "69f64eb00dc045398755c440b152225d544301a345a146a16e86a56a0c52b7c94b2c331520e976dbb821f18d31930aafbd25bb85961e3517e0665414ce0cbcff"
SOURCE_URL = "https://downloads.sourceforge.net/project/keepass/KeePass%202.x/2.61.1/KeePass-2.61.1-Source.zip"
SOURCE_SHA256 = "711bd9ec7076661678469e51bae876debac07a08c32f1b1c6b3b8fe5e761c13a"


def digest(path, algorithm):
    with path.open("rb") as source:
        return hashlib.file_digest(source, algorithm).hexdigest()


def sdk_part(bounds):
    start, end = bounds
    part = WORK / f"sdk-{start}-{end}.part"
    if part.exists() and part.stat().st_size == end - start + 1:
        return part
    for attempt in range(3):
        try:
            request = urllib.request.Request(SDK_URL, headers={"Range": f"bytes={start}-{end}"})
            with urllib.request.urlopen(request, timeout=60) as response:
                if response.status != 206 or response.headers.get("Content-Range") != f"bytes {start}-{end}/{SDK_SIZE}":
                    raise RuntimeError("SDK server did not honor exact range")
                content = response.read(end - start + 2)
            if len(content) != end - start + 1:
                raise RuntimeError("Truncated SDK part")
            part.write_bytes(content)
            return part
        except Exception:
            if attempt == 2:
                raise RuntimeError("Unable to download complete SDK part") from None


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    sdk = WORK / "dotnet-sdk.tar.gz"
    existing = sdk.stat().st_size if sdk.exists() else 0
    if existing > SDK_SIZE:
        raise SystemExit("Unexpected SDK size; preserve and inspect the archive")
    if existing < SDK_SIZE:
        step = 16 * 1024 * 1024
        ranges = [(start, min(start + step, SDK_SIZE) - 1) for start in range(existing, SDK_SIZE, step)]
        # A completed but truncated response can be resumed. Final digest is mandatory.
        with ThreadPoolExecutor(max_workers=4) as workers:
            parts = list(workers.map(sdk_part, ranges))
        with sdk.open("ab") as output:
            for part in parts:
                output.write(part.read_bytes())
        for part in parts:
            part.unlink()
    if digest(sdk, "sha512") != SDK_SHA512:
        raise SystemExit("SDK SHA-512 mismatch: archive was not extracted or executed")
    destination = WORK / "dotnet"
    destination.mkdir(exist_ok=True)
    with tarfile.open(sdk) as archive:
        archive.extractall(destination, filter="data")
    print("Verified and extracted isolated .NET SDK 10.0.401", flush=True)
    source = WORK / "KeePass-2.61.1-Source.zip"
    if not source.exists():
        with urllib.request.urlopen(SOURCE_URL, timeout=60) as response:
            source.write_bytes(response.read(16 * 1024 * 1024))
    if digest(source, "sha256") != SOURCE_SHA256:
        raise SystemExit("KeePass source SHA-256 mismatch: archive was not extracted")
    destination = WORK / "keepass-source"
    destination.mkdir(exist_ok=True)
    with zipfile.ZipFile(source) as archive:
        for member in archive.infolist():
            path = Path(member.filename)
            if path.is_absolute() or ".." in path.parts or (member.external_attr >> 16) & 0o170000 == 0o120000:
                raise SystemExit("Unsafe source archive member")
        archive.extractall(destination)
    print("Verified and extracted KeePass 2.61.1 source", flush=True)


if __name__ == "__main__":
    main()
