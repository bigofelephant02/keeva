#!/usr/bin/env python3
"""KeePassXC read smoke and synthetic cross-client edit/reopen checks.

No user database/password is used. This is not the F2 write-preservation gate.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
from pathlib import Path
import argparse
import base64
import hashlib
import json
import os
import secrets
import shlex
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]


def checked(args, *, secret=None, success=True, stage="command"):
    result = subprocess.run(args, input=secret, capture_output=True, timeout=60, cwd=ROOT)
    if (result.returncode == 0) != success:
        # External diagnostics might contain decrypted input. Do not forward them.
        raise RuntimeError(f"Independent synthetic fixture verification failed: {stage}")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default=shutil.which("keepassxc-cli") or "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    args = parser.parse_args()
    cli = str(Path(args.cli).resolve())
    if not Path(cli).is_file():
        raise SystemExit("KeePassXC CLI is required; pass --cli /path/to/keepassxc-cli")
    version = checked([cli, "--version"]).stdout.decode().strip()
    cargo = ["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")), "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures", "--examples", "--release"]
    subprocess.run(cargo, cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(prefix="keeplune-independent-") as temporary:
        work = Path(temporary)
        encrypted = work / "synthetic.kdbx"
        password = secrets.token_urlsafe(32).encode()
        # A low-cost KDF is explicitly confined to this temporary development fixture.
        checked([cli, "db-create", "--set-password", "--decryption-time", "100", str(encrypted)], secret=password + b"\n" + password + b"\n")
        checker = str(ROOT / "target/release/examples/check_synthetic_fixture")
        created_version = struct.unpack_from("<I", encrypted.read_bytes(), 8)[0]
        if created_version >> 16 == 3:
            rejected = checked([checker, str(encrypted)], secret=password + b"\n", success=False)
            if b"UnsupportedFormat" not in rejected.stderr:
                raise RuntimeError("Legacy format policy was not enforced")
        else:
            checked([checker, str(encrypted), "0"], secret=password + b"\n")
        # The CLI defaults to 3.1/AES. Seed 4.1 explicitly, then ask the independent
        # client to open, add groups/entries and save. This is a narrow smoke check,
        # not proof of unknown-field/history/attachment write preservation.
        encrypted = work / "cross-client.kdbx"
        checked([str(ROOT / "target/release/examples/make_fixture"), str(encrypted)])
        password = b"fixture-only"
        checked([cli, "mkdir", str(encrypted), "Nested"], secret=password + b"\n")
        checked([cli, "add", str(encrypted), "Synthetic Unicode 合成"], secret=password + b"\n")
        checked([cli, "add", str(encrypted), "Nested/Second synthetic"], secret=password + b"\n")
        content = encrypted.read_bytes()
        fingerprint = hashlib.sha256(content).hexdigest()
        checked([checker, str(encrypted), "4"], secret=password + b"\n")
        rejected = checked([checker, str(encrypted), "4"], secret=b"synthetic-wrong-password\n", success=False)
        if b"AuthenticationFailed" not in rejected.stderr:
            raise RuntimeError("Wrong password was not rejected by authentication")
        if hashlib.sha256(encrypted.read_bytes()).hexdigest() != fingerprint:
            raise RuntimeError("Read verification changed the synthetic database")
        version_word = struct.unpack_from("<I", content, 8)[0]
        keyfile_matrix = []
        for mode in ["combo", "keyfile-only"]:
            database = work / f"xc-{mode}.kdbx"
            keyfile = work / f"xc-{mode}.keyx"
            checked([str(ROOT / "target/release/examples/make_fixture"), str(database)])
            edit_args = [cli, "db-edit", "--set-key-file", str(keyfile)]
            if mode == "keyfile-only": edit_args += ["--unset-password"]
            checked([*edit_args, str(database)], secret=b"fixture-only\n", stage="KeePassXC generates keyfile and changes composite key")
            if not keyfile.is_file(): raise RuntimeError("Independent keyfile was not created")
            key_xml = keyfile.read_bytes()
            root = ET.fromstring(key_xml)
            if root.findtext("Meta/Version") != "2.0": raise RuntimeError("Unexpected independent keyfile version")
            data = root.find("Key/Data")
            raw = bytes.fromhex("".join(data.text.split()))
            if len(raw) != 32: raise RuntimeError("Unexpected independent keyfile size")
            password = b"fixture-only\n" if mode == "combo" else b"\n"
            mode_arg = [] if mode == "combo" else ["keyfile-only"]
            xc_auth = [] if mode == "combo" else ["--no-password"]
            forms = {"xml2": key_xml, "raw32": raw, "hex64": raw.hex().encode(), "xml1": ("<KeyFile><Meta><Version>1.00</Version></Meta><Key><Data>" + base64.b64encode(raw).decode() + "</Data></Key></KeyFile>").encode()}
            before = hashlib.sha256(database.read_bytes()).digest()
            for form, content in forms.items():
                candidate = work / f"{mode}-{form}.keyx"
                candidate.write_bytes(content)
                checked([checker, str(database), "2", str(candidate), *mode_arg], secret=password, stage=f"Core {mode} {form}")
                checked([cli, "db-info", "-k", str(candidate), *xc_auth, str(database)], secret=password, stage=f"KeePassXC {mode} {form}")
            wrong_key = work / f"{mode}-wrong.keyx"
            wrong_key.write_bytes(bytes([8]) * 32)
            wrong = checked([checker, str(database), "2", str(wrong_key), *mode_arg], secret=password, success=False)
            if b"AuthenticationFailed" not in wrong.stderr: raise RuntimeError("Wrong keyfile did not fail authentication")
            corrupt = work / f"{mode}-corrupt.keyx"
            data.set("Hash", "00000000" if data.get("Hash") != "00000000" else "11111111")
            corrupt.write_bytes(ET.tostring(root))
            bad = checked([checker, str(database), "2", str(corrupt), *mode_arg], secret=password, success=False)
            if b"InvalidKeyFile" not in bad.stderr: raise RuntimeError("Corrupt keyfile checksum was not rejected")
            checked([cli, "db-info", "-k", str(corrupt), *xc_auth, str(database)], secret=password, success=False, stage="KeePassXC rejects corrupt checksum")
            if hashlib.sha256(database.read_bytes()).digest() != before: raise RuntimeError("Keyfile read check changed database")
            arbitrary = work / f"{mode}-arbitrary.bin"
            arbitrary.write_bytes(secrets.token_bytes(4096))
            arbitrary_db = work / f"{mode}-arbitrary.kdbx"
            shutil.copyfile(database, arbitrary_db)
            checked([cli, "db-edit", "-k", str(keyfile), *xc_auth, "--set-key-file", str(arbitrary), str(arbitrary_db)], secret=password, stage="KeePassXC changes key to arbitrary file")
            arbitrary_before = hashlib.sha256(arbitrary_db.read_bytes()).digest()
            checked([checker, str(arbitrary_db), "2", str(arbitrary), *mode_arg], secret=password, stage="Core arbitrary hashed keyfile")
            checked([cli, "db-info", "-k", str(arbitrary), *xc_auth, str(arbitrary_db)], secret=password, stage="KeePassXC arbitrary hashed keyfile")
            if hashlib.sha256(arbitrary_db.read_bytes()).digest() != arbitrary_before: raise RuntimeError("Arbitrary keyfile read changed database")
            keyfile_matrix.append({"mode": mode, "keyfile_created_by": "KeePassXC", "formats": [*forms, "arbitrary-hashed"], "both_clients_read": "passed", "wrong_key_and_bad_checksum": "rejected", "source_unchanged": True})
        print(json.dumps({"client": "KeePassXC", "client_version": version, "cli_created_version": f"{created_version >> 16}.{created_version & 65535}", "cross_client_version": f"{version_word >> 16}.{version_word & 65535}", "synthetic": True, "seed": "Rust development fixture", "keepassxc_open_edit_save_core_reopen": "passed", "read_unlock_page_lock_close": "passed", "wrong_password": "rejected", "source_unchanged_during_core_read": True, "keyfile_matrix": keyfile_matrix, "full_write_preservation_gate": "not performed"}))


if __name__ == "__main__":
    main()
