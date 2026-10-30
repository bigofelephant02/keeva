#!/usr/bin/env python3
"""Prepare/verify fixed synthetic history GUI fixtures; no product build or GUI actions."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_keepassxc import ROOT, checked
from verify_preservation import algorithm_parameters

SECRET = b"fixture-next-only\n"
SOURCE = ROOT / "target/ui-acceptance/typed-mutations/input.kdbx"
CASES = {
    "delete": ("history-delete", "Synthetic History Delete.kdbx", "deleted.kdbx"),
    "size": ("history-size-only", "Synthetic History Size Only.kdbx", "pruned.kdbx"),
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def engine(work, command, *extra):
    result = subprocess.run([str(SDK), str(DLL), command, str(work), "aes-aes", "password", *extra],
                            cwd=ROOT, capture_output=True, timeout=60)
    with (work / "independent.log").open("ab") as log:
        log.write((command + (" " + " ".join(extra) if extra else "") + "\n").encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError("Independent history check failed; see synthetic independent.log")


def entry_histories(tree):
    return {e.findtext("UUID"): len(e.findall("History/Entry"))
            for g in tree.iter("Group") for e in g.findall("Entry")}


def current_bytes(database, xml):
    expected, count = {}, 0
    with tempfile.TemporaryDirectory(prefix="keeplune-history-baseline-") as temporary:
        destination = Path(temporary) / "attachment.bin"

        def visit(group, prefix):
            nonlocal count
            for entry in group.findall("Entry"):
                title = next(f.findtext("Value") for f in entry.findall("String") if f.findtext("Key") == "Title")
                for binary in entry.findall("Binary"):
                    name = binary.findtext("Key")
                    checked([XC, "attachment-export", str(database), prefix + title, name, str(destination)],
                            secret=SECRET, stage="synthetic history baseline attachment")
                    value = destination.read_bytes()
                    destination.unlink()
                    if name in expected and expected[name] != value:
                        raise RuntimeError("Synthetic attachment names are ambiguous")
                    expected[name] = value
                    count += 1
            for child in group.findall("Group"):
                visit(child, prefix + child.findtext("Name") + "/")

        visit(ET.fromstring(xml).find("Root/Group"), "")
    return expected, count


def prepare(case):
    directory, working_name, _ = CASES[case]
    if (SOURCE.parent / ".keeplune-interop-fixture").read_bytes() != b"synthetic-only-v1\n":
        raise RuntimeError("Synthetic source marker missing")
    work = ROOT / "target/ui-acceptance" / directory
    if work.exists():
        prior = json.loads((work / "state.json").read_text())
        if (prior.get("gui_action_performed") or (work / working_name).exists()
                or prior.get("source_sha256") != digest(SOURCE)
                or digest(work / "source.kdbx") != digest(SOURCE)
                or (work / ".keeplune-interop-fixture").read_bytes() != b"synthetic-only-v1\n"):
            raise RuntimeError("Existing fixture is not an unfinished synthetic construction")
    else:
        work.mkdir(mode=0o700)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        with (work / "source.kdbx").open("xb") as output:
            output.write(SOURCE.read_bytes())
        os.chmod(work / "source.kdbx", 0o600)
    state = {"synthetic_only": True, "case": case, "source": str(SOURCE.relative_to(ROOT)),
             "source_sha256": digest(SOURCE), "source_chain": "Independent KeePass complete PlainXml -> KeePassXC import creates KDBX",
             "construction_commands": ["EngineProbe export-history-source WORK aes-aes password [size]", "keepassxc-cli import -p -t 100 TEMP_XML INPUT_CANDIDATE", "EngineProbe compare-history-import WORK aes-aes password"],
             "xc_construction_adjustment": "PlainXml construction sets KeePass-only MasterKeyChangeForceOnce=false; original seed flag true and original ciphertext unchanged. XC construction drops reserved _LAST_MODIFIED and materializes absent standard empty fields; source existing current/history field values/protection and attachment bytes remain exact; XC may change attachment in-memory protection allocation flags, recorded explicitly. Product comparison is against actual XC baseline, never normalized",
             "xml_transfer_boundary": "Constructor checks all existing current/history fields and their protection plus attachment bytes, recording XC construction differences; product comparison is full unchanged Canonical against actual XC input. Ciphertext-only header/KDF data is outside XML transfer",
             "xc_version": checked([XC, "--version"]).stdout.decode().strip(),
             "engine_program_sha256": digest(ROOT / "foundation/interop/keepass/Program.cs"),
             "engine_assembly_sha256": digest(DLL), "gui_action_performed": False,
             "gui_working_file": working_name, "xml_recorded": False}
    xml = work / "source.xml"
    try:
        engine(work, "export-history-source", *( ["size"] if case == "size" else []))
        os.chmod(xml, 0o600)
        rounds = []
        if (work / "input.kdbx").exists():
            _, parameters = algorithm_parameters((work / "input.kdbx").read_bytes())
            rounds = [int.from_bytes(parameters.get(b"R", b""), "little")]
            if not 0 < rounds[0] <= 20_000_000:
                raise RuntimeError("Existing unfinished XC fixture exceeds admission")
        else:
            for attempt in range(8):
                candidate = work / f"xc-import-{attempt}.kdbx"
                checked([XC, "import", "-p", "-t", "100", str(xml), str(candidate)], secret=SECRET * 2,
                        stage="XC creates synthetic history fixture")
                _, parameters = algorithm_parameters(candidate.read_bytes())
                count = int.from_bytes(parameters.get(b"R", b""), "little")
                rounds.append(count)
                if 0 < count <= 20_000_000:
                    with (work / "input.kdbx").open("xb") as output:
                        output.write(candidate.read_bytes())
                    break
            else:
                raise RuntimeError("XC synthetic KDF calibration outside existing bounded admission")
        engine(work, "compare-history-import")
        baseline = ET.fromstring(xc_export(XC, work / "input.kdbx", [], SECRET))
        counts = entry_histories(baseline)
        if 3 not in counts.values():
            raise RuntimeError("XC fixture lost three-version history")
        if case == "size" and (baseline.findtext("Meta/HistoryMaxItems") != "-1" or baseline.findtext("Meta/HistoryMaxSize") != "-1"):
            raise RuntimeError("Size-only policy differs")
        with (work / working_name).open("xb") as output:
            output.write((work / "input.kdbx").read_bytes())
        os.chmod(work / working_name, 0o600)
        state.update({"input_sha256": digest(work / "input.kdbx"), "working_sha256_before": digest(work / working_name),
                      "xc_import_aes_rounds": rounds, "xc_construction_current_history_fields_protection_attachment_bytes": "passed",
                      "xc_construction_full_seed_canonical": "not claimed; construction schema differences in independent.log",
                      "product_output_canonical_against_actual_xc_input": "pending; no normalizer changes",
                      "initial_history_counts": sorted(counts.values()),
                      "prepared_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                      "gui_expected_action": "Delete oldest domain history index 0" if case == "delete" else "Change only current-vault HistoryMaxSize from unlimited to 1 byte and save; count remains unlimited"})
    finally:
        xml.unlink(missing_ok=True)
        (work / "state.json").write_text(json.dumps(state, indent=2) + "\n")
    return state


def verify(case):
    directory, working_name, snapshot = CASES[case]
    work = ROOT / "target/ui-acceptance" / directory
    if (work / ".keeplune-interop-fixture").read_bytes() != b"synthetic-only-v1\n":
        raise RuntimeError("Synthetic fixture marker missing")
    state = json.loads((work / "state.json").read_text())
    if digest(work / "input.kdbx") != state["input_sha256"]:
        raise RuntimeError("Synthetic original changed")
    with (work / snapshot).open("xb") as output:
        output.write((work / working_name).read_bytes())
    command = "delete-history" if case == "delete" else "size-only-history"
    engine(work, "compare-" + command)
    engine(work, "resave-" + command)
    engine(work, "compare-" + command, "resaved")
    before_xml = xc_export(XC, work / "input.kdbx", [], SECRET)
    before = ET.fromstring(before_xml)
    expected, count = current_bytes(work / "input.kdbx", before_xml)
    snapshots = []
    for name in [snapshot, "independent-" + snapshot]:
        path = work / name
        xml = xc_export(XC, path, [], SECRET)
        tree = ET.fromstring(xml)
        target = next(e for g in before.iter("Group") if g.findtext("Name") == "Nested 合成" for e in g.findall("Entry"))
        expected_counts = entry_histories(before)
        if case == "delete":
            expected_counts[target.findtext("UUID")] = 2
        else:
            expected_counts = {identifier: 0 for identifier in expected_counts}
        if entry_histories(tree) != expected_counts:
            raise RuntimeError("History deletion/pruning coverage differs")
        with tempfile.TemporaryDirectory(prefix="keeplune-history-current-") as tmp:
            xc_attachments(path, xml, [], SECRET, Path(tmp), expected_exports=count, expected_bytes=expected)
        snapshots.append({"file": name, "sha256": digest(path), "keepass_full_canonical": True,
                          "xc_history_counts": "passed", "xc_current_attachment_exports": count,
                          "xc_current_attachment_bytes_against_original": "passed"})
    # Root may add cold-GUI evidence while independent tools run. Merge the
    # latest receipt instead of replacing it with the pre-verification snapshot.
    state = json.loads((work / "state.json").read_text())
    state.update({"gui_action_performed": True, "independent_comparison": "passed", "snapshots": snapshots,
                  "input_unchanged": digest(work / "input.kdbx") == state["input_sha256"],
                  "normalizer_changed": False, "product_output_canonical_against_actual_xc_input": "passed", "physical_orphan_pool_gc": "Rust tests; Canonical proves surviving reference bytes"})
    (work / "state.json").write_text(json.dumps(state, indent=2) + "\n")
    return state


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["prepare", "verify"])
    parser.add_argument("case", choices=CASES)
    args = parser.parse_args()
    state = prepare(args.case) if args.operation == "prepare" else verify(args.case)
    print(json.dumps({"synthetic_only": True, "case": args.case, "operation": args.operation,
                      "passed": True, "input_sha256": state["input_sha256"]}))
