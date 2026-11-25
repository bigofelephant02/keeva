#!/usr/bin/env python3
"""XC-resaved KDBX 4.1 across SDK KDF/cipher profiles, then product edit."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import json, os, tempfile
from pathlib import Path
import xml.etree.ElementTree as ET


from verify_local_product import ROOT, checked
from verify_keepassxc import checked as xc_checked
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export
from verify_preservation import PASSWORD

def titled(xml):
    return {
        item.findtext("Value")
        for entry in ET.fromstring(xml).findall(".//Group/Entry")
        for item in entry.findall("String")
        if item.findtext("Key") == "Title"
    }

def main():
    checked(["cargo", "build", *os.environ.get("KEEPLUNE_CARGO_ARGS", "").split(),
             "--locked", "-p", "vault_storage", "--features", "local-write,dev-fixtures",
             "--example", "edit_synthetic_fixture", "--release"])
    editor = ROOT / "target/release/examples/edit_synthetic_fixture"
    cases = []
    with tempfile.TemporaryDirectory(prefix="keeplune-xc-resave-") as temporary:
        base = Path(temporary)
        for kdf in ["aes", "argon2d", "argon2id"]:
            for cipher in ["aes", "chacha"]:
                profile = kdf + "-" + cipher
                for mode in ["password", "combo", "keyfile"]:
                    work = base / (profile + "-" + mode)
                    work.mkdir()
                    (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
                    checked([str(SDK), str(DLL), "create-fields", str(work), profile, mode])
                    keyfile = work / "synthetic.keyx"
                    db = work / "input.kdbx"
                    secret, xc, _ = authentication(mode, work)
                    if mode == "password":
                        xc_checked([XC, "db-edit", "-p", str(db)], secret=PASSWORD * 3)
                    elif mode == "combo":
                        xc_checked([XC, "db-edit", "-k", str(keyfile),
                                    "--set-key-file", str(keyfile), str(db)],
                                   secret=PASSWORD)
                    else:
                        xc_checked([XC, "db-edit", "-k", str(keyfile), "--no-password",
                                    "--set-key-file", str(keyfile), str(db)],
                                   secret=b"")
                    original = db.read_bytes()
                    checked([str(editor), str(work), mode, "--staged-fields"])
                    output = work / "rust-edited.kdbx"
                    auth = list(xc)
                    if mode == "combo":
                        auth = ["-k", str(keyfile)]
                    xml = xc_checked([XC, "export", *auth, str(output)], secret=secret).stdout
                    if "SYNTHETIC_EDITED_TITLE" not in titled(xml):
                        raise RuntimeError("product edit missing after XC resave")
                    if db.read_bytes() != original:
                        raise RuntimeError("XC-resaved source changed")
                    cases.append({"profile": profile, "mode": mode, "reopen": "passed",
                                  "source_unchanged": True})
        print(json.dumps({"synthetic_only": True, "cases": cases, "case_count": len(cases),
                          "limits": ["SDK-generated KDF/cipher profiles resaved by XC",
                                     "not an XC-selected KDF/cipher matrix"]}))

if __name__ == "__main__":
    main()
