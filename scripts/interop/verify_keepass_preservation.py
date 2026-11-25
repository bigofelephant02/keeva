#!/usr/bin/env python3
"""KeePass-generated rich 4.1 matrix -> bounded Rust save -> independent comparison.

24 synthetic cases: three KDFs, two ciphers, four credential modes. No user vaults.
Decrypted XML remains in process memory; output is case labels and encrypted hashes.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import hashlib
import json
import os
from pathlib import Path
import shlex
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepassxc import ROOT, checked
from verify_preservation import check_algorithm_header, normalize, changed_paths

SDK = ROOT / "target/interop-tools/dotnet/dotnet"
DLL = ROOT / "target/interop-tools/keepass-engine-bin/Release/net10.0/EngineProbe.dll"
XC = "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli"


def authentication(mode, work):
    secret = b"\n" if mode in ("keyfile", "empty-combo") else b"fixture-only\n"
    key = [] if mode == "password" else [str(work / "synthetic.keyx")]
    xc = [] if mode == "password" else ["-k", *key]
    if mode == "keyfile":
        xc.append("--no-password")
    core = key + (["keyfile-only"] if mode == "keyfile" else [])
    return secret, xc, core


def xc_export(cli, database, auth, secret):
    return checked([cli, "export", *auth, str(database)], secret=secret, stage="KeePassXC rich fixture export").stdout


def xc_attachments(database, xml, auth, secret, work, expected_exports=2, expected_bytes=None):
    """Export current bytes via XC; history-only byte fidelity is checked by KeePass."""
    pool = {}
    exports = 0

    def visit(group, prefix):
        nonlocal exports
        for entry in group.findall("Entry"):
            title = next(field.findtext("Value") for field in entry.findall("String") if field.findtext("Key") == "Title")
            for binary in entry.findall("Binary"):
                destination = work / "exported-attachment.bin"
                checked([XC, "attachment-export", *auth, str(database), prefix + title, binary.findtext("Key"), str(destination)], secret=secret, stage="KeePassXC current attachment bytes")
                data = destination.read_bytes()
                destination.unlink()
                expected = (expected_bytes or {"shared.bin": bytes([0, 1, 255, 7])}).get(binary.findtext("Key"))
                if expected is None or data != expected:
                    raise RuntimeError("KeePassXC current attachment bytes changed")
                pool[binary.find("Value").get("Ref")] = hashlib.sha256(data).hexdigest()
                exports += 1
            # XC CLI does not export history-only bytes. Use a labeled relationship
            # token here; the independent KeePass comparator checks actual bytes.
            for binary in entry.findall("History/Entry/Binary"):
                reference = binary.find("Value").get("Ref")
                if binary.findtext("Key") == "history-only.bin":
                    pool[reference] = "history-only-relation-checked-by-KeePass"
        for child in group.findall("Group"):
            visit(child, prefix + child.findtext("Name") + "/")

    visit(ET.fromstring(xml).find("Root/Group"), "")
    if exports != expected_exports:
        raise RuntimeError("KeePassXC current attachment coverage incomplete")
    return pool


def core_check(database, mode, work):
    secret, _, core = authentication(mode, work)
    command = [str(ROOT / "target/release/examples/check_synthetic_fixture"), str(database), "2", *core]
    checked(command, secret=secret, stage="Core rich fixture read/page/lock")
    if mode in ("password", "combo", "empty-combo"):
        result = checked(command, secret=b"synthetic-wrong\n", success=False, stage="Core wrong composite password")
        if b"AuthenticationFailed" not in result.stderr:
            raise RuntimeError("Wrong password did not fail authentication")
    if mode != "password":
        wrong_key = work / "wrong.keyx"
        wrong_key.write_bytes(bytes([8]) * 32)
        wrong = command[:3] + [str(wrong_key)] + (["keyfile-only"] if mode == "keyfile" else [])
        result = checked(wrong, secret=secret, success=False, stage="Core wrong composite keyfile")
        if b"AuthenticationFailed" not in result.stderr:
            raise RuntimeError("Wrong keyfile did not fail authentication")


def main():
    bootstrap = subprocess.run(["python3", "scripts/interop/verify_keepass_engine.py"], cwd=ROOT, capture_output=True, check=True)
    engine = json.loads(bootstrap.stdout)
    subprocess.run(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")), "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures", "--examples", "--release"], cwd=ROOT, check=True)
    cases = []
    profiles = [kdf + "-" + cipher for kdf in ["aes", "argon2d", "argon2id"] for cipher in ["aes", "chacha"]]
    with tempfile.TemporaryDirectory(prefix="keeplune-keepass-matrix-") as temporary:
        for profile in profiles:
            for mode in ["password", "combo", "keyfile", "empty-combo"]:
                work = Path(temporary) / (profile + "-" + mode)
                work.mkdir()
                (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
                checked([str(SDK), str(DLL), "create", str(work), profile, mode], stage="KeePass creates rich synthetic input")
                source = work / "input.kdbx"
                before = source.read_bytes()
                if struct.unpack_from("<I", before, 8)[0] != 0x00040001:
                    raise RuntimeError("Independent input is not KDBX 4.1")
                check_algorithm_header(before, profile)
                core_check(source, mode, work)
                status = checked([str(ROOT / "target/release/examples/inspect_synthetic_write_status"), str(work), mode], stage="Core normal fixture write restrictions")
                restriction = json.loads(status.stdout)
                if restriction["can_save"] or restriction["read_only_reasons"] != ["writer_unavailable", "format_not_fully_validated", "no_storage_source"]:
                    raise RuntimeError("Normal fixture restrictions unexpectedly changed")

                secret, auth, _ = authentication(mode, work)
                before_xml = xc_export(XC, source, auth, secret)
                before_pool = xc_attachments(source, before_xml, auth, secret, work)
                checked([str(ROOT / "target/release/examples/roundtrip_synthetic_fixture"), str(work), "preserve", mode], stage="Rust bounded rich fixture roundtrip")
                output = work / "rust.kdbx"
                content = output.read_bytes()
                check_algorithm_header(content, profile)
                checked([str(SDK), str(DLL), "compare", str(work), profile, mode], stage="KeePass exact semantic and history attachment comparison")
                checked([str(SDK), str(DLL), "resave", str(work), profile, mode], stage="KeePass independently saves Rust output")
                checked([str(SDK), str(DLL), "compare-resaved", str(work), profile, mode], stage="KeePass resaved content remains equivalent")
                core_check(work / "independent.kdbx", mode, work)
                core_check(output, mode, work)
                after_xml = xc_export(XC, output, auth, secret)
                after_pool = xc_attachments(output, after_xml, auth, secret, work)
                differences = changed_paths(normalize(before_xml, before_pool), normalize(after_xml, after_pool))
                if differences:
                    raise RuntimeError("KeePassXC semantic comparison changed structural paths: " + ", ".join(differences))
                if source.read_bytes() != before:
                    raise RuntimeError("Independent source changed")
                cases.append({"profile": profile, "credentials": mode, "source_sha256": hashlib.sha256(before).hexdigest(), "output_sha256": hashlib.sha256(content).hexdigest(), "keepass_exact_semantics_and_history_bytes": "passed", "keepass_resave_core_reopen": "passed", "keepassxc_semantics_and_current_attachment_bytes": "passed", "core_correct_wrong_credentials_page_lock": "passed", "source_unchanged": True})
    print(json.dumps({"engine": engine, "keepassxc_version": checked([XC, "--version"]).stdout.decode().strip(), "synthetic": True, "cases": cases, "case_count": len(cases), "keepass_exclusions": ["Generator", "HeaderHash", "binary pool IDs replaced by content hashes", "dictionary order normalized"], "keepassxc_exclusions": ["Generator", "HeaderHash", "reserved _LAST_MODIFIED rewritten by XC parsing"], "full_f2_gate": "pending unknown-field write-refusal, packaged KeePass client, real path authorization/coordination and resource measurements"}))


if __name__ == "__main__":
    main()
