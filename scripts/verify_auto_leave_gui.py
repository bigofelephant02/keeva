#!/usr/bin/env python3
"""Independently verify fixed synthetic auto-save-before-leave output; no UI/build."""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

import verify_vault_settings_gui as base
from verify_history_gui import SECRET, current_bytes, entry_histories
from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_preservation import algorithm_parameters

WORK = base.ROOT / 'target/ui-acceptance/auto-leave82'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    base.no_links(WORK)
    if ((WORK / '.marker').read_text() != 'KEEPLUNE_SYNTHETIC_AUTO_LEAVE82_V1\n' or
            (WORK / '.keeplune-interop-fixture').read_bytes() != base.CASE_MARKER):
        raise RuntimeError('Fixed marked synthetic workspace required')
    original, saved = WORK / 'input.kdbx', WORK / 'Synthetic Auto Leave.kdbx'
    for path in (original, saved):
        base.no_links(path)
    if digest(original) != base.SOURCE_SHA or digest(saved) == base.SOURCE_SHA:
        raise RuntimeError('Pinned baseline or saved output differs from the fixed scenario')
    saved_hash = digest(saved)
    output = WORK / 'verified'
    output.mkdir(mode=0o700)
    (output / '.keeplune-interop-fixture').write_bytes(base.CASE_MARKER)
    shutil.copy2(original, output / 'input.kdbx')
    shutil.copy2(saved, output / 'off.kdbx')
    for operation, extra in [('compare-typed-save', []), ('resave-typed-save', []),
                             ('compare-typed-save', ['resaved'])]:
        result = subprocess.run([str(SDK), str(DLL), operation, str(output), 'aes-aes',
                                 'password', '1', *extra], capture_output=True, timeout=90)
        if result.returncode:
            raise RuntimeError('Independent full canonical auto-leave comparison failed')
    xml = xc_export(XC, original, [], SECRET)
    before = ET.fromstring(xml)
    expected, attachment_count = current_bytes(original, xml)
    expected_history = entry_histories(before)
    target = next(e for g in before.iter('Group') if g.findtext('Name') == 'Nested 合成'
                  for e in g.findall('Entry'))
    target_id = target.findtext('UUID')
    expected_history[target_id] += 1
    header, kdf = algorithm_parameters(original.read_bytes())
    reports = []
    for name in ('off.kdbx', 'independent-off.kdbx'):
        path = output / name
        actual_xml = xc_export(XC, path, [], SECRET)
        tree = ET.fromstring(actual_xml)
        actual_header, actual_kdf = algorithm_parameters(path.read_bytes())
        entry = next(e for g in tree.iter('Group') for e in g.findall('Entry')
                     if e.findtext('UUID') == target_id)
        title = next(f.findtext('Value') for f in entry.findall('String') if f.findtext('Key') == 'Title')
        if (title != 'Synthetic typed off' or entry_histories(tree) != expected_history or
                actual_header[2] != header[2] or actual_header[3] != header[3] or
                {k: v for k, v in actual_kdf.items() if k != b'S'} != {k: v for k, v in kdf.items() if k != b'S'}):
            raise RuntimeError('Expected title, sole history addition or encryption parameters differ')
        with tempfile.TemporaryDirectory(prefix='keeplune-auto-leave82-') as temporary:
            xc_attachments(path, actual_xml, [], SECRET, Path(temporary),
                           expected_exports=attachment_count, expected_bytes=expected)
        reports.append({'snapshot': name, 'sha256': digest(path), 'complete_canonical': 'passed',
                        'xc_title_history_attachment_bytes_parameters': 'passed'})
    if digest(saved) != saved_hash or digest(original) != base.SOURCE_SHA:
        raise RuntimeError('Product or baseline changed during independent verification')
    report = {'synthetic_only': True, 'normalizer_changed': False,
              'expected_change': 'one title edit with one history snapshot',
              'original_unchanged': True, 'snapshots': reports}
    (WORK / 'verification.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({'synthetic_only': True, 'canonical_snapshots': len(reports), 'passed': True}))


if __name__ == '__main__':
    main()
