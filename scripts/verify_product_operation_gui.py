#!/usr/bin/env python3
"""Verify only fixed synthetic save/backup/copy outputs; never build or drive UI."""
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

WORK = base.ROOT / 'target/ui-acceptance/product-simplification79'
CASES = {'saved': 'Synthetic Simple Operations.kdbx',
         'backup': 'output/Synthetic Simple Operations 备份.kdbx',
         'copy': 'output/simple-copy.kdbx'}


def main():
    base.no_links(WORK)
    if (WORK / '.marker').read_text() != 'KEEPLUNE_SYNTHETIC_PRODUCT_SIMPLIFICATION79_V1\n':
        raise RuntimeError('Fixed synthetic operation marker required')
    original = WORK / 'input.kdbx'
    if hashlib.sha256(original.read_bytes()).hexdigest() != base.SOURCE_SHA:
        raise RuntimeError('Pinned rich baseline changed')
    xml = xc_export(XC, original, [], SECRET)
    baseline = ET.fromstring(xml)
    payloads, attachment_count = current_bytes(original, xml)
    counts, histories = base.counts(baseline), entry_histories(baseline)
    header, kdf = algorithm_parameters(original.read_bytes())
    reports = []
    for case, relative in CASES.items():
        product = WORK / relative
        base.no_links(product)
        before = hashlib.sha256(product.read_bytes()).hexdigest()
        output = WORK / ('verified-' + case)
        output.mkdir(mode=0o700)
        (output / '.keeplune-interop-fixture').write_bytes(base.CASE_MARKER)
        shutil.copy2(original, output / 'input.kdbx')
        shutil.copy2(product, output / 'renamed.kdbx')
        for operation, extra in [('compare-typed-metadata', []), ('resave-typed-metadata', []),
                                 ('compare-typed-metadata', ['resaved'])]:
            result = subprocess.run([str(SDK), str(DLL), operation, str(output), 'aes-aes', 'password', *extra],
                                    capture_output=True, timeout=90)
            if result.returncode:
                raise RuntimeError('Independent canonical operation comparison failed')
        for name in ('renamed.kdbx', 'independent-renamed.kdbx'):
            path = output / name
            actual_xml = xc_export(XC, path, [], SECRET)
            tree = ET.fromstring(actual_xml)
            actual_header, actual_kdf = algorithm_parameters(path.read_bytes())
            if (base.counts(tree) != counts or entry_histories(tree) != histories or
                    actual_header[2] != header[2] or actual_header[3] != header[3] or
                    {k: v for k, v in actual_kdf.items() if k != b'S'} != {k: v for k, v in kdf.items() if k != b'S'}):
                raise RuntimeError('Payload, history or encryption parameters changed')
            with tempfile.TemporaryDirectory(prefix='keeplune-operation79-attachments-') as temporary:
                xc_attachments(path, actual_xml, [], SECRET, Path(temporary),
                               expected_exports=attachment_count, expected_bytes=payloads)
            reports.append({'case': case, 'snapshot': name,
                            'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                            'complete_canonical': 'passed', 'xc_histories_attachment_bytes_parameters': 'passed'})
        if hashlib.sha256(product.read_bytes()).hexdigest() != before:
            raise RuntimeError('Product file changed during independent checks')
    result = {'synthetic_only': True, 'counts': counts, 'snapshots': reports,
              'expected_name_change_only': True, 'normalizer_changed': False}
    (WORK / 'verification.json').write_text(json.dumps(result, indent=2) + '\n')
    print(json.dumps({'synthetic_only': True, 'canonical_snapshots': len(reports), 'passed': True}))


if __name__ == '__main__':
    main()
