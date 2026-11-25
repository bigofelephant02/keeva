#!/usr/bin/env python3
"""Independent KeePassXC rich XML -> KDBX -> Rust -> KeePassXC preservation probe.

Only temporary synthetic fixtures. Diagnostics contain structural paths, never values.
This probe does not replace the separate KeePass engine/client gate.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import base64
import copy
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zlib

from verify_keepassxc import ROOT, checked

PASSWORD = b"fixture-only\n"
STAMP = "2026-01-02T03:04:05Z"


def synthetic_icon_png():
    """Visible 48px fixture icon with valid PNG checksums; no external assets."""
    size = 48

    def chunk(kind, payload):
        return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))

    rows = []
    for y in range(size):
        row = bytearray(b"\x00")
        for x in range(size):
            inside = 5 <= x < size - 5 and 5 <= y < size - 5
            diamond = abs(x - 24) + abs(y - 24) <= 12
            row.extend((255, 255, 255, 255) if diamond else (37, 99, 187, 255) if inside else (0, 0, 0, 0))
        rows.append(bytes(row))
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(b"".join(rows), 9))
        + chunk(b"IEND", b"")
    )


def put(parent, tag, text):
    node = parent.find(tag)
    if node is None:
        node = ET.SubElement(parent, tag)
    node.text = text
    return node


def custom(parent):
    data = put(parent, "CustomData", None)
    item = ET.SubElement(data, "Item")
    put(item, "Key", "Keeplune.Synthetic")
    put(item, "Value", "合成 metadata")
    put(item, "LastModificationTime", STAMP)


def rich_xml(xml):
    root = ET.fromstring(xml)
    meta, group = root.find("Meta"), root.find("Root/Group")
    put(meta, "DatabaseName", "Synthetic preservation 合成")
    put(meta, "DatabaseDescription", "Development fixture only")
    custom(meta)
    icons = put(meta, "CustomIcons", None)
    icon = ET.SubElement(icons, "Icon")
    icon_id = base64.b64encode(bytes(range(16))).decode()
    put(icon, "UUID", icon_id)
    put(icon, "Name", "Synthetic icon")
    put(icon, "LastModificationTime", STAMP)
    put(icon, "Data", base64.b64encode(synthetic_icon_png()).decode())
    binaries = put(meta, "Binaries", None)
    ET.SubElement(binaries, "Binary", ID="0", Compressed="False").text = base64.b64encode(b"Synthetic attachment\x00\xff").decode()
    put(group, "Tags", "synthetic;合成")
    custom(group)
    entries = group.findall("Entry")
    for index, entry in enumerate(entries):
        put(entry, "QualityCheck", "False")
        put(entry, "CustomIconUUID", icon_id)
        put(entry, "Tags", "fixture;unicode")
        put(entry, "PreviousParentGroup", group.findtext("UUID"))
        custom(entry)
        field = ET.SubElement(entry, "String")
        put(field, "Key", "Synthetic protected custom")
        put(field, "Value", "合成 secret").set("ProtectInMemory", "True")
        field = ET.SubElement(entry, "String")
        put(field, "Key", "Synthetic empty")
        put(field, "Value", "")
        if index == 0:
            otp = ET.SubElement(entry, "String")
            put(otp, "Key", "otp")
            put(otp, "Value", "otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP&issuer=Fixture&algorithm=SHA256&digits=8&period=30")
        binary = ET.SubElement(entry, "Binary")
        put(binary, "Key", "synthetic.bin")
        put(binary, "Value", None).set("Ref", "0")
    history = put(entries[0], "History", None)
    old = copy.deepcopy(entries[0])
    old.remove(old.find("History"))
    old.find("Times/LastModificationTime").text = STAMP
    history.append(old)
    older = copy.deepcopy(old)
    older.find("Times/LastModificationTime").text = "2025-01-02T03:04:05Z"
    history.insert(0, older)
    # Keep ordered history items with an attachment shared by current entries.
    deleted = root.find("Root/DeletedObjects")
    if deleted is None:
        deleted = ET.SubElement(root.find("Root"), "DeletedObjects")
    item = ET.SubElement(deleted, "DeletedObject")
    put(item, "UUID", base64.b64encode(bytes([99]) * 16).decode())
    put(item, "DeletionTime", STAMP)
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)


def attachment_pool(cli, database, xml, work):
    root = ET.fromstring(xml)
    pool = {}
    entries = root.findall("Root/Group/Entry")
    if len(entries) != 2:
        raise RuntimeError("Unexpected synthetic entry count")
    for index, entry in enumerate(entries):
        title = next(field.findtext("Value") for field in entry.findall("String") if field.findtext("Key") == "Title")
        binary = entry.find("Binary")
        destination = work / f"attachment-{index}.bin"
        checked([cli, "attachment-export", str(database), title, binary.findtext("Key"), str(destination)], secret=PASSWORD, stage="independent attachment export")
        data = destination.read_bytes()
        destination.unlink()
        if data != b"Synthetic attachment\x00\xff":
            raise RuntimeError("Synthetic attachment bytes changed")
        reference = binary.find("Value").get("Ref")
        pool[reference] = hashlib.sha256(data).hexdigest()
    return pool


def normalize(xml, external_pool):
    root = ET.fromstring(xml)
    # KeePassXC 2.7.12 CustomData::set updates this reserved value while parsing.
    # It can therefore change on export alone. Its preservation needs the separate
    # KeePass engine check; never exclude user keys or LastModificationTime elements.
    # https://github.com/keepassxreboot/keepassxc/blob/2.7.12/src/core/CustomData.cpp
    for data in root.findall(".//CustomData"):
        for item in list(data):
            if item.findtext("Key") == "_LAST_MODIFIED":
                data.remove(item)
    # Compare attachment contents independent of serialization's binary pool IDs.
    pool = dict(external_pool)
    for binary in root.findall("Meta/Binaries/Binary"):
        value = base64.b64decode(binary.text or "")
        if binary.get("Compressed") == "True":
            import gzip
            value = gzip.decompress(value)
        pool[binary.get("ID")] = hashlib.sha256(value).hexdigest()
    for value in root.findall(".//Entry/Binary/Value"):
        reference = value.attrib.pop("Ref", None)
        if reference is not None:
            value.text = pool[reference]
    binaries = root.find("Meta/Binaries")
    if binaries is not None:
        root.find("Meta").remove(binaries)
    for tag in ["Generator", "HeaderHash"]:
        item = root.find("Meta/" + tag)
        if item is not None:
            root.find("Meta").remove(item)

    def canonical(node):
        children = [canonical(child) for child in node]
        # Fields/custom data/icons are dictionaries; history and group child order matter.
        if node.tag not in ("Group", "History", "Root"):
            children.sort()
        elif node.tag == "Group":
            regular = sorted(child for child in children if child[0] not in ("Group", "Entry"))
            children = regular + [child for child in children if child[0] in ("Group", "Entry")]
        return (node.tag, tuple(sorted(node.attrib.items())), (node.text or "") if not children else "", tuple(children))
    return canonical(root)


def changed_paths(left, right, prefix=""):
    path = prefix + "/" + left[0]
    if left[:3] != right[:3]:
        return [path]
    if len(left[3]) != len(right[3]):
        return [path + "/child-count"]
    output = []
    for a, b in zip(left[3], right[3]):
        output.extend(changed_paths(a, b, path))
    return sorted(set(output))


def verify_comparison(xml, pool):
    """Prove meaningful corruptions cannot pass this acceptance comparator."""
    expected = normalize(xml, pool)
    paths = ["Root/Group/Tags", "Root/Group/Entry/QualityCheck", "Meta/CustomIcons/Icon/Name", "Meta/CustomIcons/Icon/LastModificationTime", "Root/Group/Entry/PreviousParentGroup", "Root/Group/Entry/CustomData/Item[Key='Keeplune.Synthetic']/Value", "Root/Group/Entry/History/Entry/Times/LastModificationTime"]
    for path in paths:
        modified = ET.fromstring(xml)
        node = modified.find(path)
        if node is None:
            raise RuntimeError("Synthetic comparison coverage missing")
        node.text = "SYNTHETIC_MUTATION"
        if normalize(ET.tostring(modified), pool) == expected:
            raise RuntimeError("Semantic comparator missed a mutation at " + path)
    modified = ET.fromstring(xml)
    history = modified.find("Root/Group/Entry/History")
    history[:] = list(reversed(history))
    if normalize(ET.tostring(modified), pool) == expected:
        raise RuntimeError("Semantic comparator missed history order")


def algorithm_parameters(content):
    """Public header metadata only; no authenticated payload or credentials."""
    fields = {}
    offset = 12
    while offset < len(content):
        kind = content[offset]
        size = struct.unpack_from("<I", content, offset + 1)[0]
        fields[kind] = content[offset + 5:offset + 5 + size]
        offset += 5 + size
        if kind == 0:
            break
    dictionary = fields[11]
    offset = 2
    values = {}
    while dictionary[offset] != 0:
        offset += 1
        size = struct.unpack_from("<I", dictionary, offset)[0]
        key = dictionary[offset + 4:offset + 4 + size]
        offset += 4 + size
        size = struct.unpack_from("<I", dictionary, offset)[0]
        values[key] = dictionary[offset + 4:offset + 4 + size]
        offset += 4 + size
    return fields, values


def check_algorithm_header(content, profile):
    """Check the six cases actually encode the selected algorithm identifiers."""
    if profile == "preserve":
        return
    fields, values = algorithm_parameters(content)
    kdf, cipher = profile.split("-")
    cipher_ids = {"aes": "31c1f2e6bf714350be5805216afc5aff", "chacha": "d6038a2b8b6f4cb5a524339a31dbb59a"}
    kdf_ids = {"aes": "c9d9f39a628a4460bf740d08c18a4fea", "argon2d": "ef636ddf8c29444b91f7a9a403e30a0c", "argon2id": "9e298b1956db4773b23dfc3ec6f0a1e6"}
    if fields[2].hex() != cipher_ids[cipher] or values[b"$UUID"].hex() != kdf_ids[kdf]:
        raise RuntimeError("Synthetic algorithm case did not encode its selected algorithms")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", default="/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli")
    args = parser.parse_args()
    cli = args.cli
    subprocess.run(["cargo", "build", *shlex.split(os.environ.get("KEEPLUNE_CARGO_ARGS", "")), "--locked", "-p", "vault_kdbx", "--features", "dev-fixtures", "--examples", "--release"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(prefix="keeplune-preservation-") as temporary:
        work = Path(temporary)
        (work / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
        seed = work / "seed.kdbx"
        checked([str(ROOT / "target/release/examples/make_fixture"), str(seed)])
        exported = checked([cli, "export", str(seed)], secret=PASSWORD).stdout
        xml = work / "synthetic.xml"
        xml.write_bytes(rich_xml(exported))
        database = work / "input.kdbx"
        # KeePassXC's minimum is 100ms; load-dependent AES calibration may
        # exceed Core's finite 20M-round cap. Generate distinct disposable inputs
        # until one fits, at most eight tries. Never alter a generated source or
        # weaken Core limits; record rejected public KDF metadata explicitly.
        calibration = []
        for attempt in range(8):
            candidate = work / f"import-{attempt}.kdbx"
            checked([cli, "import", "-p", "-t", "100", str(xml), str(candidate)], secret=PASSWORD * 2, stage="rich XML import")
            _, parameters = algorithm_parameters(candidate.read_bytes())
            if parameters[b"$UUID"].hex() not in ("c9d9f39a628a4460bf740d08c18a4fea", "7c02bb8279a74ac0927d114a00648238"):
                raise RuntimeError("Synthetic import no longer uses expected AES KDF")
            rounds = int.from_bytes(parameters[b"R"], "little")
            accepted = 0 < rounds <= 20_000_000
            calibration.append({"attempt": attempt, "aes_rounds": rounds, "accepted_within_fixture_budget": accepted})
            if accepted:
                shutil.copyfile(candidate, database)
                break
        else:
            rounds = [item["aes_rounds"] for item in calibration]
            raise RuntimeError(
                "Independent fixture calibration exceeded Core budget in all eight attempts "
                f"(observed AES rounds {min(rounds)}..{max(rounds)}, Core limit 20000000)"
            )
        before = database.read_bytes()
        if struct.unpack_from("<I", before, 8)[0] != 0x00040001:
            raise RuntimeError("Independent fixture did not remain KDBX 4.1")
        baseline_xml = checked([cli, "export", str(database)], secret=PASSWORD).stdout
        baseline = ET.fromstring(baseline_xml)
        # Prove the independent client actually retained the 4.1 fixture features.
        for path in ["Root/Group/Tags", "Root/Group/Entry/QualityCheck", "Root/Group/Entry/String[Key='otp']/Value", "Meta/CustomIcons/Icon/Name", "Root/Group/Entry/History/Entry/Binary", "Root/DeletedObjects/DeletedObject"]:
            if baseline.find(path) is None:
                raise RuntimeError("Independent import omitted required synthetic feature")
        before_pool = attachment_pool(cli, database, baseline_xml, work)
        verify_comparison(baseline_xml, before_pool)
        differences = []
        matrix = []
        profiles = ["preserve"] + [kdf + "-" + cipher for kdf in ["aes", "argon2d", "argon2id"] for cipher in ["aes", "chacha"]]
        for profile in profiles:
            case = work / profile
            case.mkdir()
            (case / ".keeplune-interop-fixture").write_bytes(b"synthetic-only-v1\n")
            shutil.copyfile(database, case / "input.kdbx")
            checked([str(ROOT / "target/release/examples/roundtrip_synthetic_fixture"), str(case), profile], stage="bounded Rust synthetic roundtrip " + profile)
            result_db = case / "rust.kdbx"
            content = result_db.read_bytes()
            if struct.unpack_from("<I", content, 8)[0] != 0x00040001:
                raise RuntimeError("Synthetic writer changed the format version")
            check_algorithm_header(content, profile)
            after_xml = checked([cli, "export", str(result_db)], secret=PASSWORD, stage="independent reopen after Rust save").stdout
            after_pool = attachment_pool(cli, result_db, after_xml, case)
            changes = changed_paths(normalize(baseline_xml, before_pool), normalize(after_xml, after_pool))
            differences.extend(changes)
            checked([str(ROOT / "target/release/examples/check_synthetic_fixture"), str(result_db), "2"], secret=PASSWORD, stage="Core reopens saved synthetic fixture")
            matrix.append({"profile": profile, "sha256": hashlib.sha256(content).hexdigest(), "algorithm_header": "retained" if profile == "preserve" else "matched selected UUIDs", "independent_reopen_and_attachment_bytes": "passed", "semantic_comparison": "failed" if changes else "passed", "core_reopen_page_lock": "passed"})
        if database.read_bytes() != before:
            raise RuntimeError("Independent source was changed")
        version = struct.unpack_from("<I", before, 8)[0]
        result = {"client": "KeePassXC", "client_version": checked([cli, "--version"]).stdout.decode().strip(), "synthetic": True, "source_version": f"{version >> 16}.{version & 65535}", "source_unchanged": True, "semantic_comparison": "failed" if differences else "passed", "changed_structural_paths": sorted(set(differences)), "matrix": matrix, "attachment_bytes": "independently exported and matched for two current entries; shared history ref compared", "comparison_exclusions": ["Generator", "HeaderHash", "KeePassXC reserved _LAST_MODIFIED rewritten during parsing"], "full_f2_gate": "pending separate KeePass, reserved timestamp, history-only attachment, unknown fields and independent algorithm inputs"}
        result["synthetic_import_calibration"] = calibration
        result["source_sha256"] = hashlib.sha256(before).hexdigest()
        print(json.dumps(result, ensure_ascii=False))
        if differences:
            raise SystemExit(1)


if __name__ == "__main__":
    main()
