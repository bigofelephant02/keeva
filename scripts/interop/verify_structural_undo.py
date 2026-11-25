#!/usr/bin/env python3
"""Independent synthetic structural Undo/Redo checks; never invokes Cargo or Flutter.

Queue separately: build official engine, prepare, run cfg(test) Native exporter
with KEEPLUNE_SYNTHETIC_UNDO_DIR, then verify. No user database is accepted.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import uuid
import xml.etree.ElementTree as ET

from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_keepassxc import ROOT
from verify_preservation import check_algorithm_header

WORK = ROOT / "target/structural-undo-interop"
MARKER = b"KEEPLUNE_SYNTHETIC_STRUCTURAL_UNDO_V1\n"
CASES = ["entry_move", "entry_tags_add", "entry_tags_remove", "entry_trash", "entry_restore", "entry_copy",
         "group_create", "group_rename", "group_move", "group_trash", "group_restore", "batch_move", "batch_tags",
         "batch_trash", "batch_copy", "disabled_bin_restore", "disabled_bin_group_restore", "first_bin", "multi_step"]
SECRET = b"fixture-only\n"
SOURCES = [ROOT / "foundation/interop/keepass" / name for name in
           ["Program.cs", "StructuralUndo.cs", "Headless.cs", "EngineProbe.csproj"]]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def engine_record():
    if not DLL.is_file() or DLL.stat().st_mtime_ns < max(p.stat().st_mtime_ns for p in SOURCES):
        raise RuntimeError("Build the current independent engine first; no stale DLL acceptance")
    return {"assembly_sha256": digest(DLL), "sources": {str(p.relative_to(ROOT)): digest(p) for p in SOURCES}}


def marker():
    if WORK.is_symlink() or not WORK.is_dir() or (WORK / ".marker").is_symlink() or (WORK / ".marker").read_bytes() != MARKER:
        raise RuntimeError("Fixed synthetic workspace marker missing")


def command(operation, *args):
    result = subprocess.run([str(SDK), str(DLL), operation, str(WORK), "aes-aes", "password", *args],
                            cwd=ROOT, capture_output=True, timeout=60)
    with (WORK / "independent.log").open("ab") as log:
        log.write((operation + (" " + " ".join(args) if args else "") + "\n").encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError("Independent structural check failed; see marked workspace independent.log")


def prepare():
    record = engine_record()
    WORK.mkdir(mode=0o700, exist_ok=True)
    if WORK.is_symlink() or any(WORK.iterdir()):
        raise RuntimeError("Structural seed requires a new empty fixed synthetic workspace")
    with (WORK / ".marker").open("xb") as output:
        output.write(MARKER)
    command("structural-seed")
    targets = json.loads((WORK / "targets.json").read_text())
    for value in targets.values():
        if str(uuid.UUID(value)) != value:
            raise RuntimeError("Synthetic target identity is not canonical")
    hashes = {name: digest(WORK / name) for name in ["input.kdbx", "disabled-bin.kdbx", "first-bin.kdbx", "targets.json"]}
    for name in ["input.kdbx", "disabled-bin.kdbx", "first-bin.kdbx"]:
        check_algorithm_header((WORK / name).read_bytes(), "aes-aes")
    state = {"synthetic_only": True, "profile": "aes-aes", "credentials": "password", "engine": record,
             "seed_sha256": hashes, "native_exporter_executed": False,
             "native_exporter_command": "KEEPLUNE_SYNTHETIC_UNDO_DIR=$PWD/target/structural-undo-interop cargo test -p vault_native --features local-product real_typed_structural_forward_save_undo_save_redo_save_matrix -- --test-threads=1",
             "scope": "Official KeePass rich seed; Native typed candidate/save/inverse/save/redo/save exporter is queued separately",
             "gui_verified": False}
    (WORK / "state.json").write_text(json.dumps(state, indent=2) + "\n")
    return state


def current_attachment_count(xml):
    return sum(len(entry.findall("Binary")) for group in ET.fromstring(xml).iter("Group") for entry in group.findall("Entry"))


def selected_attachment_count(xml, identity):
    raw = uuid.UUID(identity).bytes
    import base64
    encoded = base64.b64encode(raw).decode()
    entry = next(e for group in ET.fromstring(xml).iter("Group") for e in group.findall("Entry") if e.findtext("UUID") == encoded)
    return len(entry.findall("Binary"))


def verify():
    marker()
    record = engine_record()
    state = json.loads((WORK / "state.json").read_text())
    for name, expected in state["seed_sha256"].items():
        if (WORK / name).is_symlink() or digest(WORK / name) != expected:
            raise RuntimeError("Synthetic source or UUID manifest changed")
    targets = json.loads((WORK / "targets.json").read_text())
    case_results = []
    for case in CASES:
        directory = WORK / case
        if directory.is_symlink() or not directory.is_dir():
            raise RuntimeError("Missing or unsafe synthetic Native export")
        source = "disabled-bin.kdbx" if case.startswith("disabled_bin_") else "first-bin.kdbx" if case == "first_bin" else "input.kdbx"
        if digest(directory / "before.kdbx") != state["seed_sha256"][source]:
            raise RuntimeError("Native case did not begin with its independently generated source")
        mapping = json.loads((directory / "mapping.json").read_text())
        if mapping.get("case") != case:
            raise RuntimeError("Native mapping case mismatch")
        if "forward_revision" in mapping:
            if not (mapping["forward_revision"] > 0 and mapping["undo_revision"] == mapping["forward_revision"] + 1
                    and mapping["redo_revision"] == mapping["undo_revision"] + 1):
                raise RuntimeError("Native structural revisions did not advance exactly once")
        phases = [f"{direction}-{index}" for direction in ["forward", "undo", "redo"] for index in [1, 2, 3]] if case == "multi_step" else ["forward", "undo", "redo"]
        baseline = xc_export(XC, directory / "before.kdbx", [], SECRET)
        count = current_attachment_count(baseline)
        primary_count = selected_attachment_count(baseline, targets["entry_primary"])
        secondary_count = selected_attachment_count(baseline, targets["entry_secondary"])
        snapshots = []
        for phase in phases:
            path = directory / (phase + ".kdbx")
            if path.is_symlink():
                raise RuntimeError("Native snapshot may not be a symlink")
            command("structural-compare", case, phase)
            command("structural-resave", case, phase)
            command("structural-compare", case, phase, "resaved")
            expected_exports = count
            copied = phase != "undo" if case in ["entry_copy", "batch_copy"] else phase in ["forward-3", "redo-3"] if case == "multi_step" else False
            if copied:
                expected_exports += primary_count + (secondary_count if case == "batch_copy" else 0)
            for candidate in [path, directory / ("independent-" + phase + ".kdbx")]:
                xml = xc_export(XC, candidate, [], SECRET)
                with tempfile.TemporaryDirectory(prefix="keeplune-structural-attachments-") as temporary:
                    xc_attachments(candidate, xml, [], SECRET, Path(temporary), expected_exports=expected_exports)
                snapshots.append({"file": str(candidate.relative_to(WORK)), "sha256": digest(candidate),
                                  "keepass_full_canonical": "passed", "xc_reopen": "passed",
                                  "xc_current_attachment_exports": expected_exports,
                                  "xc_current_attachment_bytes": "passed"})
        case_results.append({"case": case, "source_unchanged": digest(directory / "before.kdbx") == state["seed_sha256"][source], "snapshots": snapshots})
    external = WORK / "external_rewrite"
    status = json.loads((external / "result.json").read_text())
    if status != {"blocked": True, "cipher_unchanged": True} or digest(external / "after-external.kdbx") != state["seed_sha256"]["input.kdbx"]:
        raise RuntimeError("External rewrite refusal evidence differs")
    for name, expected in state["seed_sha256"].items():
        if digest(WORK / name) != expected:
            raise RuntimeError("Synthetic original changed during independent verification")
    state.update({"engine_verified": record, "native_exporter_executed": True, "cases": case_results,
                  "case_count": len(case_results), "snapshot_count_including_independent_resaves": sum(len(case["snapshots"]) for case in case_results),
                  "external_rewrite_refused_and_not_overwritten": True, "normalizer_changed": False,
                  "limits": ["Native exporter uses synthetic directory callbacks, not App Sandbox or actual GUI",
                             "XC selects attachments by group/title path; copy UUID byte identity is independently proven by KeePass Canonical",
                             "Binary pool orphan collection is covered by Rust tests; Canonical proves surviving current/history byte references",
                             "One synthetic AES/AES password profile, not the entire algorithm/credential/F2 matrix"]})
    (WORK / "state.json").write_text(json.dumps(state, indent=2) + "\n")
    return state


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=["prepare", "verify"])
    args = parser.parse_args()
    result = prepare() if args.operation == "prepare" else verify()
    print(json.dumps({"synthetic_only": True, "operation": args.operation, "passed": True,
                      "case_count": result.get("case_count"), "snapshots": result.get("snapshot_count_including_independent_resaves")}))
