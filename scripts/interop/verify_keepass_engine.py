#!/usr/bin/env python3
"""Build/run a headless official KeePass engine probe, never a product dependency."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import hashlib
import json
import os
from pathlib import Path
import subprocess
import zipfile

from prepare_keepass_interop import ROOT, WORK, SDK_SHA512, SOURCE_SHA256, digest


def main():
    if digest(WORK / "dotnet-sdk.tar.gz", "sha512") != SDK_SHA512:
        raise SystemExit("Independent SDK archive integrity failed")
    archive = WORK / "KeePass-2.61.1-Source.zip"
    if digest(archive, "sha256") != SOURCE_SHA256:
        raise SystemExit("Independent KeePass source archive integrity failed")
    source = WORK / "keepass-source"
    with zipfile.ZipFile(archive) as zipped:
        expected = {name for name in zipped.namelist() if name.startswith("KeePassLib/") and name.endswith(".cs")}
        actual = {str(path.relative_to(source)) for path in (source / "KeePassLib").rglob("*.cs")}
        if actual != expected:
            raise SystemExit("Unexpected/missing independent source files")
        for name in expected:
            if hashlib.sha256(zipped.read(name)).digest() != hashlib.sha256((source / name).read_bytes()).digest():
                raise SystemExit("Independent KeePass source was modified")
    sdk = str(WORK / "dotnet/dotnet")
    environment = {**os.environ, "DOTNET_CLI_HOME": str(WORK / "dotnet-home"), "NUGET_PACKAGES": str(WORK / "nuget"), "DOTNET_CLI_TELEMETRY_OPTOUT": "1"}
    project = ROOT / "foundation/interop/keepass/EngineProbe.csproj"
    if not project.with_name("packages.lock.json").exists():
        raise SystemExit("Independent tool dependency lock is missing")
    output = WORK / "keepass-engine-bin"
    intermediate = WORK / "keepass-engine-obj"
    build = subprocess.run([sdk, "build", str(project), "--nologo", "-c", "Release", "-p:RestoreLockedMode=true", f"-p:BaseOutputPath={output}/", f"-p:BaseIntermediateOutputPath={intermediate}/", f"-p:MSBuildProjectExtensionsPath={intermediate}/"], cwd=ROOT, env=environment, capture_output=True, timeout=120)
    (WORK / "keepass-engine-build.log").write_bytes(build.stdout + build.stderr)
    if build.returncode:
        raise SystemExit("Independent engine build failed; see target/interop-tools/keepass-engine-build.log")
    assembly = output / "Release/net10.0/EngineProbe.dll"
    result = subprocess.run([sdk, str(assembly)], cwd=ROOT, env=environment, capture_output=True, timeout=60)
    expected_output = b"PASS: independent KeePass 2.61.1 engine synthetic in-memory KDBX 4.1 save/load\n"
    if result.returncode or result.stdout != expected_output:
        raise SystemExit("Independent engine synthetic runtime probe failed")
    print(json.dumps({"engine": "KeePassLib 2.61.1", "sdk": "10.0.401", "source_archive_sha256": SOURCE_SHA256, "upstream_cs_sources": "verified unchanged", "headless_adaptation": "see foundation/interop/keepass/README.md", "synthetic_in_memory_4_1_save_load": "passed", "comparator_negative_mutations": 9, "packaged_client_or_full_interoperability_gate": "not performed"}))


if __name__ == "__main__":
    main()
