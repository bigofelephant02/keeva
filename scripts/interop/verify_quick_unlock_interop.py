#!/usr/bin/env python3
"""Independent password-only KDBX 4.1 quick-factor compatibility; synthetic only."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

from verify_keepassxc import ROOT, checked
from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_preservation import check_algorithm_header, normalize, changed_paths


def main():
    bootstrap = subprocess.run(["python3", "scripts/interop/verify_keepass_engine.py"], cwd=ROOT,
                               capture_output=True, check=True)
    engine = json.loads(bootstrap.stdout)
    subprocess.run(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")),
                    "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures,local-write",
                    "--example", "quick_unlock_synthetic_fixture", "--release"], cwd=ROOT, check=True)
    probe = str(ROOT / "target/release/examples/quick_unlock_synthetic_fixture")
    expected = b"Synthetic quick codec roundtrip completed; independent comparison still required.\n"
    cases = []
    with tempfile.TemporaryDirectory(prefix="keeplune-quick-interop-") as temporary:
        root = Path(temporary)
        unmarked = root / "unmarked"
        unmarked.mkdir()
        checked([probe, str(unmarked)], success=False, stage="reject unmarked synthetic workspace")
        for kdf in ("aes", "argon2d", "argon2id"):
            for cipher in ("aes", "chacha"):
                profile = kdf + "-" + cipher
                work = root / profile
                work.mkdir()
                (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
                checked([str(SDK), str(DLL), "create", str(work), profile, "password"],
                        stage="independent rich synthetic input")
                source = work / "input.kdbx"
                before = source.read_bytes()
                check_algorithm_header(before, profile)
                before_xml = xc_export(XC, source, [], b"fixture-only\n")
                before_pool = xc_attachments(source, before_xml, [], b"fixture-only\n", work)
                result = checked([probe, str(work)], stage="Rust password-factor quick decode and encoding")
                if result.stdout != expected:
                    raise RuntimeError("Unexpected quick fixture probe output")
                output = work / "rust.kdbx"
                encoded = output.read_bytes()
                check_algorithm_header(encoded, profile)
                checked([str(SDK), str(DLL), "compare", str(work), profile, "password"],
                        stage="independent full semantics and history attachment bytes")
                checked([str(SDK), str(DLL), "resave", str(work), profile, "password"],
                        stage="independent resave")
                checked([str(SDK), str(DLL), "compare-resaved", str(work), profile, "password"],
                        stage="independent resave full comparison")
                after_xml = xc_export(XC, output, [], b"fixture-only\n")
                after_pool = xc_attachments(output, after_xml, [], b"fixture-only\n", work)
                if changed_paths(normalize(before_xml, before_pool), normalize(after_xml, after_pool)):
                    raise RuntimeError("Independent quick path semantic comparison failed")
                checked([probe, str(work)], success=False, stage="quick fixture never overwrites output")
                if source.read_bytes() != before or output.read_bytes() != encoded:
                    raise RuntimeError("Quick fixture source or existing output changed")
                cases.append({"profile": profile, "credentials": "password-only",
                              "source_sha256": hashlib.sha256(before).hexdigest(),
                              "output_sha256": hashlib.sha256(encoded).hexdigest(),
                              "independent_semantics_history_and_current_attachment_bytes": "passed",
                              "independent_resave": "passed", "wrong_digest_refused": True,
                              "source_unchanged": True, "existing_output_unchanged": True})
    print(json.dumps({"synthetic_only": True, "engine": engine,
                      "keepassxc_version": checked([XC, "--version"]).stdout.decode().strip(),
                      "case_count": len(cases), "cases": cases,
                      "unmarked_workspace_refused": True,
                      "platform_biometrics_or_lifecycle_acceptance": False,
                      "limits": ["KDBX 4.0 and composite credentials are not covered",
                                 "Uses explicit development fixture KDF costs; product KDF configuration is unchanged",
                                 "Independent comparators retain their documented normalization exclusions"]}))


if __name__ == "__main__":
    main()
