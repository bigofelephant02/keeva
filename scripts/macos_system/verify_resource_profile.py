#!/usr/bin/env python3
"""macOS release reader profiles, exclusively fresh synthetic inputs, no product UI."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
from pathlib import Path
import argparse
import hashlib
import json
import os
import platform
import re
import shlex
import subprocess
import tempfile
from datetime import datetime, timezone

ROOT = Path(__file__).resolve().parents[2]
CASES = ("small", "nodes", "text", "binary", "aes-limit", "argon-memory", "argon-work")


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def run_profile(output):
    if platform.system() != "Darwin":
        raise SystemExit("Resource RSS profiles require macOS /usr/bin/time -l")
    output = output.resolve()
    if output.exists():
        raise SystemExit("Refuse an existing report; choose a new output path")
    output.parent.mkdir(parents=True, exist_ok=True)
    extra = shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", ""))
    build = ["cargo", "build", *extra, "--locked", "--release", "-p", "vault_kdbx",
             "--features", "dev-fixtures", "--example", "make_resource_fixture",
             "--example", "check_synthetic_fixture"]
    with (ROOT / "target/f2-resource-profile-build.log").open("w") as log:
        subprocess.run(build, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
    maker = ROOT / "target/release/examples/make_resource_fixture"
    reader = ROOT / "target/release/examples/check_synthetic_fixture"
    env = dict(os.environ, LC_ALL="C")
    hardware = {}
    for key in ("hw.memsize", "hw.physicalcpu", "hw.logicalcpu", "machdep.cpu.brand_string"):
        hardware[key] = subprocess.check_output(["/usr/sbin/sysctl", "-n", key], text=True).strip()
    source_files = [ROOT / "Cargo.lock", ROOT / "rust-toolchain.toml", Path(__file__).resolve(),
                    ROOT / "vendor/keepass/keeplune.patch", ROOT / "vendor/keepass/UPSTREAM.json"]
    for crate in ("vault_domain", "vault_application", "vault_kdbx"):
        source_files.extend((ROOT / "crates" / crate / "src").rglob("*.rs"))
    source_files.append(ROOT / "crates/vault_kdbx/examples/make_resource_fixture.rs")
    source_files.append(ROOT / "crates/vault_kdbx/examples/check_synthetic_fixture.rs")
    report = {
        "date": datetime.now().astimezone().date().isoformat(),
        "started_at_utc": datetime.now(timezone.utc).isoformat(),
        "status": "running", "synthetic_only": True,
        "scope": "ordinary KdbxCodec in dev-enabled release CLI: unlock/page/lock/close; not shipped GUI/extension or concurrent-process qualification",
        "tool": "macOS /usr/bin/time -l; compilation and fixture generation excluded",
        "timing_resolution_seconds": 0.01, "macos_version": platform.mac_ver()[0], "hardware": hardware,
        "rustc": subprocess.check_output(["rustc", "--version"], text=True).strip(),
        "executables_sha256": {"generator": digest(maker), "reader": digest(reader)},
        "source_sha256": {str(p.relative_to(ROOT)): digest(p) for p in sorted(source_files)},
        "cases": [], "current_case": None,
    }

    def save():
        temporary = output.with_suffix(output.suffix + ".tmp")
        temporary.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
        temporary.replace(output)

    save()
    try:
        with tempfile.TemporaryDirectory(prefix="keeplune-resource-", dir=ROOT / "target") as directory:
            workspace = Path(directory)
            (workspace / ".synthetic-workspace").write_text("Keeplune synthetic storage workspace v1\n")
            for mode in CASES:
                report["current_case"] = {"case": mode, "stage": "generating"}
                save()
                path = workspace / (mode + ".kdbx")
                generated = subprocess.run([str(maker), str(path), mode], cwd=ROOT, env=env,
                                           text=True, capture_output=True, check=True)
                metadata = json.loads(generated.stdout)
                assert metadata["synthetic"] is True and metadata["case"] == mode
                original = digest(path)
                case = {**metadata, "source_bytes": path.stat().st_size, "source_sha256": original,
                        "samples": []}
                for index in range(3):
                    report["current_case"] = {"case": mode, "stage": "reading", "sample": index}
                    save()
                    result = subprocess.run(["/usr/bin/time", "-l", str(reader), str(path), str(metadata["entries"])],
                                            cwd=ROOT, env=env, input="fixture-only\n", capture_output=True, text=True)
                    if result.returncode:
                        report["reader_returncode"] = result.returncode
                        coarse = re.search(r"Synthetic fixture check failed: ([A-Za-z_]+)", result.stderr)
                        if coarse:
                            report["coarse_error"] = coarse[1]
                        raise RuntimeError("synthetic reader failed")
                    assert "PASS: bounded synthetic KDBX unlock" in result.stdout
                    timing = re.search(r"([\d.]+) real\s+([\d.]+) user\s+([\d.]+) sys", result.stderr)
                    rss = re.search(r"(\d+)\s+maximum resident set size", result.stderr)
                    assert timing and rss
                    case["samples"].append({"index": index, "wall_seconds": float(timing[1]),
                                            "user_seconds": float(timing[2]), "system_seconds": float(timing[3]),
                                            "max_rss_bytes": int(rss[1]), "reader_passed": True})
                case["source_unchanged"] = digest(path) == original
                assert case["source_unchanged"]
                report["cases"].append(case)
                save()
                print(json.dumps({"completed_synthetic_case": mode, "samples": 3}), flush=True)
        report["status"] = "passed"
        report["finished_at_utc"] = datetime.now(timezone.utc).isoformat()
        report["current_case"] = None
        report["limits"] = ["individual synthetic stress cases, not exhaustive combinations or process-wide RSS bound",
                            "AES10 is explicit fixture-only; separate AES20M and Argon256MiB/8GiB-work cases retained",
                            "single machine, ordered samples, wall time affected by scheduling; not signed GUI/extension certification",
                            "no claim all decrypted temporary buffers are zeroized"]
        save()
    except BaseException as error:
        report["status"] = "failed"
        report["failure_type"] = type(error).__name__
        save()
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "target/f2-work-resource-profile.json")
    run_profile(parser.parse_args().output)
