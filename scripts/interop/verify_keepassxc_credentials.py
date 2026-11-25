#!/usr/bin/env python3
"""KeePassXC-imported KDBX 4.1 credential matrix -> product staged edit -> reopen."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import json, os, struct, tempfile
from pathlib import Path
import xml.etree.ElementTree as ET


from verify_local_product import ROOT, checked
from verify_keepassxc import checked as xc_checked
from verify_keepass_preservation import XC
from verify_preservation import PASSWORD, rich_xml

def title(xml):
    for entry in ET.fromstring(xml).findall(".//Group/Entry"):
        for item in entry.findall("String"):
            if item.findtext("Key") == "Title":
                yield item.findtext("Value")

def main():
    checked(["cargo", "build", *os.environ.get("KEEPLUNE_CARGO_ARGS", "").split(),
             "--locked", "-p", "vault_storage", "--features", "local-write,dev-fixtures",
             "--example", "edit_synthetic_fixture", "--release"])
    checked(["cargo", "build", *os.environ.get("KEEPLUNE_CARGO_ARGS", "").split(),
             "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures",
             "--example", "make_fixture", "--release"])
    editor = ROOT / "target/release/examples/edit_synthetic_fixture"
    maker = ROOT / "target/release/examples/make_fixture"
    cases = []
    with tempfile.TemporaryDirectory(prefix="keeplune-xc-cred-") as temporary:
        base = Path(temporary)
        seed = base / "seed.kdbx"
        checked([str(maker), str(seed)])
        seed_xml = base / "seed.xml"
        seed_xml.write_bytes(xc_checked([XC, "export", str(seed)], secret=PASSWORD).stdout)
        rich = base / "rich.xml"
        rich.write_bytes(rich_xml(seed_xml.read_bytes()))
        for mode in ["password", "combo", "keyfile", "empty-combo"]:
            work = base / mode
            work.mkdir()
            (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            keyfile = work / "synthetic.keyx"
            keyfile.write_bytes(bytes([7]) * 32)
            db = work / "input.kdbx"
            xc_checked([XC, "import", "-p", "-t", "100", str(rich), str(db)], secret=PASSWORD * 2)
            if struct.unpack_from("<I", db.read_bytes(), 8)[0] != 0x00040001:
                raise RuntimeError("KeePassXC import did not produce KDBX 4.1")
            if mode in ("combo", "keyfile"):
                args = [XC, "db-edit", "--set-key-file", str(keyfile)]
                if mode == "keyfile":
                    args.append("--unset-password")
                args.append(str(db))
                xc_checked(args, secret=PASSWORD)
            elif mode == "empty-combo":
                xc_checked([XC, "db-edit", "--set-key-file", str(keyfile), str(db)], secret=PASSWORD)
                xc_checked([XC, "db-edit", "-p", "-k", str(keyfile), str(db)],
                           secret=PASSWORD + b"\ny\n")
            original = db.read_bytes()
            checked([str(editor), str(work), mode, "--staged-fields"])
            output = work / "rust-edited.kdbx"
            auth = []
            if mode in ("combo", "keyfile", "empty-combo"):
                auth += ["-k", str(keyfile)]
            if mode == "keyfile":
                auth.append("--no-password")
            secret = b"\n" if mode == "empty-combo" else (b"" if mode == "keyfile" else PASSWORD)
            try:
                xml = xc_checked([XC, "export", *auth, str(output)], secret=secret).stdout
            except Exception:
                print("failed mode", mode, "auth", auth, flush=True)
                raise
            if "SYNTHETIC_EDITED_TITLE" not in set(title(xml)):
                raise RuntimeError("product edit missing after KeePassXC reopen")
            if db.read_bytes() != original:
                raise RuntimeError("KeePassXC source changed")
            cases.append({"mode": mode, "source_version": "4.1", "reopen": "passed",
                          "source_unchanged": True})
        print(json.dumps({"synthetic_only": True, "cases": cases, "case_count": len(cases),
                          "limits": ["KeePassXC default KDF/cipher only",
                                     "KDF algorithm/cipher matrix from SDK remains separate"]}))

if __name__ == "__main__":
    main()
