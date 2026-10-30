#!/usr/bin/env python3
"""Prepare/verify three fixed synthetic GUI structural Undo/Redo cases.

Never launches the app, Cargo, Flutter or .NET build. The operator opens each
case's Synthetic Structural Undo.kdbx and captures forward.kdbx, undo.kdbx,
redo.kdbx after the corresponding real GUI saves. No user path is accepted.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import uuid

from verify_structural_undo import MARKER, SECRET, digest, engine_record, current_attachment_count
from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_keepassxc import ROOT
from verify_preservation import check_algorithm_header

WORK = ROOT / "target/ui-acceptance/structural-undo"
SOURCE = ROOT / "target/structural-undo-interop"
CASES = ("entry_move", "entry_tags_add", "group_rename")
WORKING_NAME = "Synthetic Structural Undo.kdbx"


def no_links(path):
    """Reject linked ancestors, marked workspace entries and dangling links."""
    for item in (path, *path.parents):
        if item.is_symlink():
            raise RuntimeError("Synthetic workspace must not contain linked paths")
    if path.is_dir():
        for item in path.iterdir():
            if item.is_symlink():
                raise RuntimeError("Synthetic workspace must not contain linked entries")
            if item.is_dir():
                no_links(item)


def marked(path):
    no_links(path)
    if not path.is_dir() or not (path / ".marker").is_file() or (path / ".marker").read_bytes() != MARKER:
        raise RuntimeError("Exact synthetic structural marker is required")


def write_json(path, value):
    with path.open("x", encoding="utf-8") as output:
        json.dump(value, output, indent=2)
        output.write("\n")


def prepare():
    # Source must be the original independently generated and still unchanged
    # seed, never a GUI-mutated input or caller-supplied database.
    marked(SOURCE)
    seed_state = json.loads((SOURCE / "state.json").read_text())
    for name in ("input.kdbx", "targets.json"):
        if digest(SOURCE / name) != seed_state["seed_sha256"][name]:
            raise RuntimeError("Independent synthetic source changed")
    targets = json.loads((SOURCE / "targets.json").read_text())
    if not isinstance(targets, dict) or not targets or any(str(uuid.UUID(value)) != value for value in targets.values()):
        raise RuntimeError("Canonical independent target UUID mapping is required")
    check_algorithm_header((SOURCE / "input.kdbx").read_bytes(), "aes-aes")
    no_links(WORK)
    if WORK.exists():
        raise RuntimeError("GUI preparation requires a new fixed workspace; existing data is never overwritten")
    # Refuse linked parents before creating the exact fixed location.
    WORK.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    no_links(WORK)
    WORK.mkdir(mode=0o700)
    with (WORK / ".marker").open("xb") as output:
        output.write(MARKER)
    for name in ("input.kdbx", "targets.json"):
        shutil.copyfile(SOURCE / name, WORK / name)
    mappings = {}
    for case in CASES:
        directory = WORK / case
        directory.mkdir(mode=0o700)
        for name in ("before.kdbx", WORKING_NAME):
            shutil.copyfile(WORK / "input.kdbx", directory / name)
        mapping = {"case": case, "created_entry_ids": [], "created_group_ids": []}
        write_json(directory / "mapping.json", mapping)
        mappings[case] = digest(directory / "mapping.json")
    state = {"synthetic_only": True, "profile": "aes-aes", "credentials": "password",
             "source": str(SOURCE.relative_to(ROOT)),
             "seed_sha256": {name: digest(WORK / name) for name in ("input.kdbx", "targets.json")},
             "mapping_sha256": mappings, "gui_verified": False,
             "gui_cases": {
                 "entry_move": "Move entry_primary to group_destination, save once; Undo/save then Redo/save",
                 "entry_tags_add": "Add shared and undo-added to entry_primary preserving all original tags; Undo/save then Redo/save",
                 "group_rename": "Rename group_subject to SYNTHETIC_UNDO_RENAMED_GROUP and set tags to only undo-group; Undo/save then Redo/save"},
             "limits": ["Each case begins independently from before.kdbx; no created UUIDs or workspace-field-save substitute",
                        "GUI execution and ciphertext capture are performed separately, not claimed by prepare"]}
    write_json(WORK / "state.json", state)
    return state


def command(operation, case, phase, *args):
    result = subprocess.run([str(SDK), str(DLL), operation, str(WORK), "aes-aes", "password", case, phase, *args],
                            cwd=ROOT, capture_output=True, timeout=60)
    with (WORK / "independent.log").open("ab") as log:
        log.write((" ".join((operation, case, phase, *args)) + "\n").encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError("Strict independent GUI structural comparison failed; see fixed workspace log")


def verify(selected):
    marked(WORK)
    record = engine_record()  # An already-built current comparer is required.
    state = json.loads((WORK / "state.json").read_text())
    for name, expected in state["seed_sha256"].items():
        if name not in ("input.kdbx", "targets.json") or digest(WORK / name) != expected:
            raise RuntimeError("GUI seed or target mapping changed")
    results = []
    for case in selected:
        directory = WORK / case
        no_links(directory)
        if not directory.is_dir() or digest(directory / "before.kdbx") != state["seed_sha256"]["input.kdbx"]:
            raise RuntimeError("GUI case must begin with its independently generated input")
        if digest(directory / "mapping.json") != state["mapping_sha256"][case]:
            raise RuntimeError("GUI case mapping changed")
        mapping = json.loads((directory / "mapping.json").read_text())
        if mapping != {"case": case, "created_entry_ids": [], "created_group_ids": []}:
            raise RuntimeError("GUI cases must not introduce created UUID mappings")
        baseline = xc_export(XC, directory / "before.kdbx", [], SECRET)
        attachment_count = current_attachment_count(baseline)
        snapshots = []
        for phase in ("forward", "undo", "redo"):
            path = directory / (phase + ".kdbx")
            if not path.is_file():
                raise RuntimeError("Capture each real GUI saved phase before verification")
            if (directory / ("independent-" + phase + ".kdbx")).exists():
                raise RuntimeError("Independent resave output already exists; verification never overwrites it")
            captured_hash = digest(path)
            check_algorithm_header(path.read_bytes(), "aes-aes")
            command("structural-compare", case, phase)
            command("structural-resave", case, phase)
            command("structural-compare", case, phase, "resaved")
            for candidate in (path, directory / ("independent-" + phase + ".kdbx")):
                xml = xc_export(XC, candidate, [], SECRET)
                with tempfile.TemporaryDirectory(prefix="keeplune-gui-structural-attachments-") as temporary:
                    xc_attachments(candidate, xml, [], SECRET, Path(temporary), expected_exports=attachment_count)
                snapshots.append({"file": str(candidate.relative_to(WORK)), "sha256": digest(candidate),
                                  "keepass_full_canonical": "passed", "independent_resave_comparison": "passed",
                                  "xc_current_attachment_exports": attachment_count, "xc_attachment_bytes": "passed"})
            if digest(path) != captured_hash:
                raise RuntimeError("GUI phase changed while it was being independently verified")
        results.append({"case": case, "before_sha256": digest(directory / "before.kdbx"), "snapshots": snapshots})
    # Final source/mapping hashes must still match; retain any failed partial
    # outputs rather than silently overwriting or normalizing a second attempt.
    for name, expected in state["seed_sha256"].items():
        if digest(WORK / name) != expected:
            raise RuntimeError("Synthetic original changed during GUI comparison")
    for result in results:
        write_json(WORK / result["case"] / "verification.json",
                   {"synthetic_only": True, "engine": record, "normalizer_changed": False, **result})
    no_links(WORK)
    state["verified_cases"] = []
    for case in CASES:
        receipt = WORK / case / "verification.json"
        if receipt.is_file():
            verified = json.loads(receipt.read_text())
            if verified.get("engine") != record or verified.get("normalizer_changed") is not False:
                raise RuntimeError("Completed GUI cases must use the same frozen independent comparer")
            state["verified_cases"].append(case)
    state["gui_verified"] = state["verified_cases"] == list(CASES)
    # state.json is the script-owned preparation receipt, never a KDBX file.
    (WORK / "state.json").write_text(json.dumps(state, indent=2) + "\n")
    return state


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("prepare", "verify"))
    parser.add_argument("--case", choices=CASES, help="Verify one completed GUI case; default verifies all three")
    args = parser.parse_args()
    if args.operation == "prepare" and args.case:
        parser.error("prepare always creates all three independent cases")
    result = prepare() if args.operation == "prepare" else verify((args.case,) if args.case else CASES)
    print(json.dumps({"synthetic_only": True, "operation": args.operation,
                      "prepared_cases": list(CASES), "verified_cases": result.get("verified_cases", []),
                      "gui_verified": result["gui_verified"]}))
