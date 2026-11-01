#!/usr/bin/env python3
"""Independently verify fixed synthetic auto-resume output; never drive UI/build."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

import verify_vault_settings_gui as base
from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_history_gui import SECRET, current_bytes, entry_histories
from verify_preservation import algorithm_parameters

WORK = base.ROOT / 'target/ui-acceptance/recovery-copy77'
MARKER = b'KEEPLUNE_SYNTHETIC_RECOVERY_COPY77_V1\n'


def verify(phase):
    base.no_links(WORK)
    if (WORK / '.marker').read_bytes() != MARKER or (WORK / '.keeplune-interop-fixture').read_bytes() != base.CASE_MARKER:
        raise RuntimeError('Fixed marked synthetic workspace required')
    original = WORK / 'input.kdbx'
    saved = WORK / f'working-{phase}.kdbx'
    for path in (original, saved):
        base.no_links(path)
    if hashlib.sha256(original.read_bytes()).hexdigest() != base.SOURCE_SHA or original.read_bytes() == saved.read_bytes():
        raise RuntimeError('Original baseline or changed output does not match the fixed case')
    before_hash = hashlib.sha256(saved.read_bytes()).hexdigest()
    output = WORK / f'automatic-verified-{phase}'
    output.mkdir(mode=0o700)
    (output / '.keeplune-interop-fixture').write_bytes(base.CASE_MARKER)
    shutil.copy2(original, output / 'input.kdbx')
    shutil.copy2(saved, output / 'renamed.kdbx')
    for operation, extra in [('compare-typed-metadata', []), ('resave-typed-metadata', []),
                             ('compare-typed-metadata', ['resaved'])]:
        result = subprocess.run([str(SDK), str(DLL), operation, str(output), 'aes-aes', 'password', *extra],
                                capture_output=True, timeout=90)
        if result.returncode:
            # Do not print the oracle's structural difference: it can include values.
            raise RuntimeError('Independent canonical comparison failed')
    xml = xc_export(XC, original, [], SECRET)
    expected_tree = ET.fromstring(xml)
    expected, attachment_count = current_bytes(original, xml)
    history = entry_histories(expected_tree)
    counts = base.counts(expected_tree)
    header, kdf = algorithm_parameters(original.read_bytes())
    snapshots = []
    for name in ('renamed.kdbx', 'independent-renamed.kdbx'):
        path = output / name
        actual_xml = xc_export(XC, path, [], SECRET)
        tree = ET.fromstring(actual_xml)
        actual_header, actual_kdf = algorithm_parameters(path.read_bytes())
        if (base.counts(tree) != counts or entry_histories(tree) != history or
                actual_header[2] != header[2] or actual_header[3] != header[3] or
                {k: v for k, v in actual_kdf.items() if k != b'S'} != {k: v for k, v in kdf.items() if k != b'S'}):
            raise RuntimeError('History, payload counts or encryption parameters changed')
        with tempfile.TemporaryDirectory(prefix='keeplune-resume78-attachments-') as temporary:
            xc_attachments(path, actual_xml, [], SECRET, Path(temporary),
                           expected_exports=attachment_count, expected_bytes=expected)
        snapshots.append({'file': name, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                          'complete_canonical': 'passed', 'xc_history_attachment_parameters': 'passed'})
    if hashlib.sha256(saved.read_bytes()).hexdigest() != before_hash:
        raise RuntimeError('Product output changed during independent verification')
    report = {'synthetic_only': True, 'source_path': saved.name, 'original_available': True,
              'expected_name_change_only': True, 'counts': counts, 'snapshots': snapshots,
              'product_output_unchanged_during_verification': True}
    (output / 'verification.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({'synthetic_only': True, 'source_file': saved.name,
                      'original_available': True, 'canonical_snapshots': 2, 'passed': True}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['source', 'detached'],
                        help='Fixed source filename, both originals remain available in this test')
    verify(parser.parse_args().phase)
