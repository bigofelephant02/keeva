#!/usr/bin/env python3
"""Verify only fixed synthetic restore prerequisite-save snapshots; no build/UI."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

import verify_vault_settings_gui as base
from verify_history_gui import SECRET, current_bytes, entry_histories
from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_preservation import algorithm_parameters

WORK = base.ROOT / 'target/ui-acceptance/restore-autosave83'
CASES = [('initial', 'initial-saved.kdbx', 1),
         ('presaved', 'presaved.kdbx', 2), ('restored', 'restored.kdbx', 0)]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    base.no_links(WORK)
    if ((WORK / '.marker').read_text() != 'KEEPLUNE_SYNTHETIC_RESTORE_AUTOSAVE83_V1\n' or
            (WORK / '.keeplune-interop-fixture').read_bytes() != base.CASE_MARKER):
        raise RuntimeError('Fixed marked synthetic workspace required')
    original = WORK / 'input.kdbx'
    if digest(original) != base.SOURCE_SHA:
        raise RuntimeError('Pinned rich baseline changed')
    if digest(WORK / 'blocked.kdbx') != digest(WORK / 'initial-saved.kdbx'):
        raise RuntimeError('Failed save must leave the initial ciphertext unchanged')
    if digest(WORK / 'Synthetic Restore Autosave.kdbx') != digest(WORK / 'restored.kdbx'):
        raise RuntimeError('Restored working file differs from captured output')
    backup = WORK / 'protection'
    base.no_links(backup)
    files = list(backup.iterdir())
    if any(not p.is_file() or p.is_symlink() for p in files):
        raise RuntimeError('Only regular captured protection files accepted')
    if not any(re.fullmatch(r'keeplune-backup-[0-9a-f]{16}-[0-9]+-a-[0-9]+\.kdbx', p.name)
               and digest(p) == base.SOURCE_SHA for p in files):
        raise RuntimeError('Original daily safety backup missing')
    if not any(re.fullmatch(r'keeplune-backup-[0-9a-f]{16}-[0-9]+-h-[0-9]+\.kdbx', p.name)
               and digest(p) == digest(WORK / 'presaved.kdbx') for p in files):
        raise RuntimeError('Restoration must preserve the complete just-saved version')
    xml = xc_export(XC, original, [], SECRET)
    tree = ET.fromstring(xml)
    target = next(e for g in tree.iter('Group') if g.findtext('Name') == 'Nested 合成'
                  for e in g.findall('Entry'))
    target_id = target.findtext('UUID')
    original_title = next(f.findtext('Value') for f in target.findall('String') if f.findtext('Key') == 'Title')
    original_history = entry_histories(tree)
    payloads, attachment_count = current_bytes(original, xml)
    header, kdf = algorithm_parameters(original.read_bytes())
    reports = []
    for case, filename, phase in CASES:
        product = WORK / filename
        base.no_links(product)
        before = digest(product)
        output = WORK / ('verified-' + case)
        output.mkdir(mode=0o700)
        (output / '.keeplune-interop-fixture').write_bytes(base.CASE_MARKER)
        shutil.copy2(original, output / 'input.kdbx')
        output_name = 'off.kdbx' if phase == 1 else 'on.kdbx' if phase == 2 else 'rust.kdbx'
        shutil.copy2(product, output / output_name)
        operations = ([('compare-typed-save', [str(phase)]),
                       ('resave-typed-save', [str(phase)]),
                       ('compare-typed-save', [str(phase), 'resaved'])] if phase else
                      [('compare-unmodified-gui', []), ('resave-unmodified-gui', []),
                       ('compare-unmodified-gui-resaved', [])])
        for operation, extra in operations:
            result = subprocess.run([str(SDK), str(DLL), operation, str(output), 'aes-aes',
                                     'password', *extra], capture_output=True, timeout=90)
            if result.returncode:
                raise RuntimeError('Independent full canonical restore comparison failed: ' + case)
        history = dict(original_history)
        history[target_id] += phase
        expected_title = ['Synthetic typed off', 'Synthetic typed on'][phase - 1] if phase else original_title
        independent = 'independent-' + output_name if phase else 'independent.kdbx'
        for name in (output_name, independent):
            path = output / name
            actual_xml = xc_export(XC, path, [], SECRET)
            actual = ET.fromstring(actual_xml)
            entry = next(e for g in actual.iter('Group') for e in g.findall('Entry') if e.findtext('UUID') == target_id)
            title = next(f.findtext('Value') for f in entry.findall('String') if f.findtext('Key') == 'Title')
            actual_header, actual_kdf = algorithm_parameters(path.read_bytes())
            if (title != expected_title or entry_histories(actual) != history or
                    actual_header[2] != header[2] or actual_header[3] != header[3] or
                    {k: v for k, v in actual_kdf.items() if k != b'S'} != {k: v for k, v in kdf.items() if k != b'S'}):
                raise RuntimeError('Title, history, or encryption parameters changed unexpectedly')
            with tempfile.TemporaryDirectory(prefix='keeplune-restore-autosave83-') as temporary:
                xc_attachments(path, actual_xml, [], SECRET, Path(temporary),
                               expected_exports=attachment_count, expected_bytes=payloads)
            reports.append({'case': case, 'snapshot': name, 'sha256': digest(path),
                            'complete_canonical': 'passed', 'xc_history_attachment_bytes_parameters': 'passed'})
        if digest(product) != before:
            raise RuntimeError('Product snapshot changed during verification')
    report = {'synthetic_only': True, 'normalizer_changed': False, 'blocked_original_unchanged': True,
              'just_saved_version_protected_before_restore': True, 'original_daily_backup_preserved': True,
              'snapshots': reports}
    (WORK / 'verification.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({'synthetic_only': True, 'canonical_snapshots': len(reports), 'passed': True}))


if __name__ == '__main__':
    main()
