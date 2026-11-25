#!/usr/bin/env python3
"""Authenticated synthetic unknown XML/header data and duplicate dictionary keys must not silently disappear on save."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import hashlib
import json
import os
import re
from pathlib import Path
import shlex
import subprocess
import tempfile

from verify_keepassxc import ROOT, checked
from verify_keepass_preservation import SDK, DLL, XC


def bounded_reader(args, secret=None):
    try:
        result = subprocess.run(args, input=secret, capture_output=True, timeout=5, cwd=ROOT)
    except subprocess.TimeoutExpired:
        return None
    return result


def main():
    subprocess.run(["python3", "scripts/interop/verify_keepass_engine.py"], cwd=ROOT, capture_output=True, check=True)
    subprocess.run(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")), "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures", "--examples", "--release"], cwd=ROOT, check=True)
    cases = []
    with tempfile.TemporaryDirectory(prefix="keeplune-unknown-fixture-") as temporary:
        for variant in ["element", "attribute", "comment", "header-comment", "duplicate-string", "duplicate-escaped-string", "duplicate-history-string", "duplicate-binary", "duplicate-custom", "duplicate-meta-custom", "reference-duplicate-entry", "reference-duplicate-group", "reference-current-binary", "reference-history-binary", "reference-history-uuid", "reference-icon", "reference-parent"]:
            work = Path(temporary) / variant
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            checked([str(SDK), str(DLL), "create", str(work), "aes-aes", "password"], stage="independent synthetic fixture creation")
            original = (work / "input.kdbx").read_bytes()
            checked([str(SDK), str(DLL), "mutate", str(work), variant, "password"], stage="authenticated synthetic extension mutation")
            (work / "input.kdbx").rename(work / "original.kdbx")
            (work / "mutated.kdbx").rename(work / "input.kdbx")
            source = work / "input.kdbx"
            before = source.read_bytes()
            if before == original:
                raise RuntimeError("Synthetic extension mutation did not change input")
            reference_case = variant.startswith("reference-")
            if reference_case:
                keepass = bounded_reader([str(SDK), str(DLL), "inspect", str(work), "preserve", "password"])
                keepass_status = "timed out and terminated after 5s" if keepass is None else ("accepted" if keepass.returncode == 0 else "refused invalid references")
            else:
                checked([str(SDK), str(DLL), "inspect", str(work), "preserve", "password"], stage="KeePass authenticates mutated fixture")
                keepass_status = "accepted"
            if variant.startswith("duplicate-") or reference_case:
                # Clients may correctly refuse ambiguous dictionaries. Capture
                # output privately and record only acceptance/refusal, never fields.
                xc_result = bounded_reader([XC, "db-info", str(source)], b"fixture-only\n")
                xc_status = "timed out and terminated after 5s" if xc_result is None else ("accepted" if xc_result.returncode == 0 else "refused ambiguous or invalid semantics")
            else:
                checked([XC, "db-info", str(source)], secret=b"fixture-only\n", stage="KeePassXC authenticates mutated fixture")
                xc_status = "accepted"
            core_args = [str(ROOT / "target/release/examples/check_synthetic_fixture"), str(source), "2"]
            if reference_case:
                core = bounded_reader(core_args, b"fixture-only\n")
                if core is None:
                    core_status = "timed out and terminated after 5s"
                elif core.returncode == 0:
                    core_status = "accepted"
                else:
                    diagnostic = re.search(rb"Synthetic fixture check failed: ([A-Za-z]+)", core.stderr)
                    code = diagnostic.group(1).decode() if diagnostic else "unclassified"
                    if code not in {"InvalidDatabase", "Internal", "UnsupportedFormat", "NotFound"}:
                        raise RuntimeError("Unexpected Core outcome for " + variant + ": " + code)
                    core_status = "internal error" if code == "Internal" else "refused invalid references or changed entry cardinality: " + code
            else:
                checked(core_args, secret=b"fixture-only\n", stage="Core read-only unknown extension")
                core_status = "accepted"
            restriction_status = None
            if core_status == "accepted":
                status = checked([str(ROOT / "target/release/examples/inspect_synthetic_write_status"), str(work)], stage="Rust reports coarse write restrictions")
                restriction_status = json.loads(status.stdout)
                reason = "ambiguous_keys" if variant.startswith("duplicate-") else ("unresolved_references" if reference_case else "unmodeled_data")
                if restriction_status["can_save"] or reason not in restriction_status["read_only_reasons"]:
                    raise RuntimeError("Expected coarse read-only restriction missing")
            result = checked([str(ROOT / "target/release/examples/roundtrip_synthetic_fixture"), str(work)], success=False, stage="synthetic writer refuses unknown extension")
            if b"synthetic write policy rejected" not in result.stderr or (work / "rust.kdbx").exists():
                raise RuntimeError("Unknown structure was not refused before output creation")
            if source.read_bytes() != before or (work / "original.kdbx").read_bytes() != original:
                raise RuntimeError("Unknown-data refusal changed a synthetic source")
            cases.append({"variant": variant, "sha256": hashlib.sha256(before).hexdigest(), "keepass_read": keepass_status, "keepassxc_read": xc_status, "core_read": core_status, "write_status": restriction_status, "synthetic_write": "refused before output creation", "sources_unchanged": True})
    print(json.dumps({"synthetic": True, "fixture_mutation": "pinned KeePass crypto helpers; authenticated payload/header extension; no original source changes", "cases": cases, "product_writer": "absent", "scope": "development write-admission regression, not production write approval"}))


if __name__ == "__main__":
    main()
