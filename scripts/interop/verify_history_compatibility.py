#!/usr/bin/env python3
"""KeePassXC-created 4.1 history limits -> Rust edit -> KeePassXC reopen.

Only disposable synthetic inputs and fixed fixture credentials are used.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepassxc import ROOT, checked
from verify_preservation import PASSWORD, algorithm_parameters, attachment_pool, put, rich_xml


def title(entry):
    return next(field.findtext("Value") for field in entry.findall("String") if field.findtext("Key") == "Title")


def history_entry(root):
    return next(entry for entry in root.findall("Root/Group/Entry") if entry.find("History") is not None)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    args = parser.parse_args()
    cli = args.cli
    subprocess.run(["cargo", "build", "--locked", "--release", "-p", "vault_kdbx",
                    "--features", "dev-fixtures,local-write", "--example", "make_fixture",
                    "--example", "edit_history_synthetic_fixture"], cwd=ROOT, check=True)
    result = []
    with tempfile.TemporaryDirectory(prefix="keeplune-history-interop-") as temporary:
        work = Path(temporary)
        seed = work / "seed.kdbx"
        checked([str(ROOT / "target/release/examples/make_fixture"), str(seed)])
        exported = checked([cli, "export", str(seed)], secret=PASSWORD).stdout
        for label, items, size, expected in [("count", "1", "-1", 1), ("size", "-1", "1", 0)]:
            case = work / label
            case.mkdir()
            (case / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            root = ET.fromstring(rich_xml(exported))
            put(root.find("Meta"), "HistoryMaxItems", items)
            put(root.find("Meta"), "HistoryMaxSize", size)
            xml = case / "synthetic.xml"
            xml.write_bytes(ET.tostring(root, encoding="utf-8", xml_declaration=True))
            rounds = []
            for attempt in range(8):
                candidate = case / f"import-{attempt}.kdbx"
                checked([cli, "import", "-p", "-t", "100", str(xml), str(candidate)],
                        secret=PASSWORD * 2, stage="synthetic history import")
                _, parameters = algorithm_parameters(candidate.read_bytes())
                count = int.from_bytes(parameters[b"R"], "little")
                rounds.append(count)
                if 0 < count <= 20_000_000:
                    shutil.copyfile(candidate, case / "input.kdbx")
                    break
            else:
                raise RuntimeError("KeePassXC calibration exceeded bounded Core admission")
            source = (case / "input.kdbx").read_bytes()
            if struct.unpack_from("<I", source, 8)[0] != 0x00040001:
                raise RuntimeError("KeePassXC source is not KDBX 4.1")
            baseline_xml = checked([cli, "export", str(case / "input.kdbx")], secret=PASSWORD).stdout
            baseline = ET.fromstring(baseline_xml)
            before = history_entry(baseline)
            if len(before.find("History")) != 2:
                raise RuntimeError("KeePassXC did not import two ordered history items")
            before_title = title(before)
            attachment_pool(cli, case / "input.kdbx", baseline_xml, case)
            checked([str(ROOT / "target/release/examples/edit_history_synthetic_fixture"), str(case)],
                    stage="Rust staged history edit")
            if (case / "input.kdbx").read_bytes() != source:
                raise RuntimeError("source changed")
            output = case / "rust.kdbx"
            reopened_xml = checked([cli, "export", str(output)], secret=PASSWORD,
                                   stage="KeePassXC reopens Rust history edit").stdout
            reopened = ET.fromstring(reopened_xml)
            entry = next(entry for entry in reopened.findall("Root/Group/Entry")
                         if title(entry) == "Synthetic edited history")
            history = entry.find("History")
            versions = [] if history is None else list(history)
            if len(versions) != expected:
                raise RuntimeError("history limit or current edit mismatch")
            if expected and title(versions[-1]) != before_title:
                raise RuntimeError("newest history is not the former current entry")
            if reopened.findtext("Meta/HistoryMaxItems") != items or reopened.findtext("Meta/HistoryMaxSize") != size:
                raise RuntimeError("source history metadata changed")
            attachment_pool(cli, output, reopened_xml, case)
            result.append({"case": label, "source_aes_rounds": rounds,
                           "expected_history": expected, "source_sha256": hashlib.sha256(source).hexdigest(),
                           "source_unchanged": True, "independent_reopen": "passed"})
    print(json.dumps({"synthetic_only": True, "client": "KeePassXC", "cases": result}, ensure_ascii=False))


if __name__ == "__main__":
    main()
