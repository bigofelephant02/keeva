#!/usr/bin/env python3
"""Fixed synthetic pre-accept conflict copy/reload GUI fixtures; no GUI or product build."""
import argparse
import datetime
import json
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET

import verify_vault_settings_gui as base
from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_typed_master_password import digest, engine_record, safe_file
from verify_history_gui import current_bytes, entry_histories, SECRET
from verify_preservation import algorithm_parameters

ROOT = base.ROOT
WORK = base.WORK
CASE = WORK / 'ux-copy'
RELOAD = WORK / 'ux-reload'
MARKER = b'KEEPLUNE_SYNTHETIC_VAULT_SETTINGS_COPY_GUI_V1\n'
EXTERNAL = WORK / 'conflict/external.kdbx'
EXTERNAL_SHA = 'b21f801715280df3d85eae27578f474a38d3aae4402b911e17f915ffb3c7d675'


def command(operation, *extra):
    result = subprocess.run([str(SDK), str(DLL), operation, str(CASE), 'aes-aes', 'password', *extra],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (CASE / 'independent.log').open('ab') as log:
        log.write((operation + '\n').encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent copy comparison failed; scoped evidence retained')


def prepare():
    base.no_links(WORK)
    base.no_links(EXTERNAL)
    if safe_file(WORK, '.marker').read_bytes() != base.MARKER:
        raise RuntimeError('Existing fixed synthetic parent marker required')
    if digest(base.SOURCE) != base.SOURCE_SHA or digest(EXTERNAL) != EXTERNAL_SHA:
        raise RuntimeError('Pinned old-model or independently resaved external source changed')
    if CASE.exists() or RELOAD.exists():
        raise RuntimeError('New independent UX branches required; never overwrite existing evidence')
    engine = engine_record()
    xml = xc_export(XC, base.SOURCE, [], SECRET)
    initial = base.counts(ET.fromstring(xml))
    for branch in [RELOAD, CASE]:
        branch.mkdir(mode=0o700)
        with (branch / '.copy-marker').open('xb') as output:
            output.write(MARKER)
        with (branch / '.keeplune-interop-fixture').open('xb') as output:
            output.write(base.CASE_MARKER)
        base.copy_new(base.SOURCE, branch / 'input.kdbx')
        base.copy_new(base.SOURCE, branch / 'working.kdbx')
        base.copy_new(EXTERNAL, branch / 'external.kdbx')
        state = {'synthetic_only': True, 'engine': engine, 'source_sha256': base.SOURCE_SHA,
                 'external_sha256': EXTERNAL_SHA, 'source_counts': initial,
                 'normalizer_changed': False, 'prepared_at_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
                 'scope': branch.name,
                 'gui': {'external_replacement_observed': False, 'preaccept_conflict_shown': False,
                         'copy_chosen': False, 'initial_copy_reopened': False,
                         'pending_inputs_retained': False, 'settings_saved': False,
                         'original_source_preserved': False}}
        with (branch / 'state.json').open('x') as output:
            json.dump(state, output, indent=2)
            output.write('\n')
    return {'prepared': ['ux-reload/working.kdbx', 'ux-copy/working.kdbx']}


def verify():
    base.no_links(CASE)
    if safe_file(CASE, '.copy-marker').read_bytes() != MARKER or safe_file(CASE, '.keeplune-interop-fixture').read_bytes() != base.CASE_MARKER:
        raise RuntimeError('Fixed UX-copy marker missing')
    state = json.loads(safe_file(CASE, 'state.json').read_text())
    if state['engine'] != engine_record() or (CASE / 'verification.json').exists():
        raise RuntimeError('Engine changed or completed receipt exists')
    if any(value is not True for value in state['gui'].values()):
        raise RuntimeError('Actual preaccept copy GUI observations incomplete')
    if digest(safe_file(CASE, 'input.kdbx')) != base.SOURCE_SHA or digest(base.SOURCE) != base.SOURCE_SHA:
        raise RuntimeError('Old in-memory-model baseline changed')
    for name in ['external.kdbx', 'working.kdbx']:
        if digest(safe_file(CASE, name)) != EXTERNAL_SHA:
            raise RuntimeError('Original source was overwritten instead of preserving external bytes')
    if digest(safe_file(CASE, 'copy.kdbx')) != digest(safe_file(CASE, 'saved.kdbx')):
        raise RuntimeError('Current new copy differs from its saved capture')
    # Initial copy is re-encrypted: semantic identity, never a guessed equality
    # of ciphertext hashes, proves it came from the old model before metadata.
    command('compare-vault-settings-copy-initial')
    command('compare-vault-settings-faults', 'copy-limits')
    command('resave-vault-settings-faults', 'copy-limits')
    command('compare-vault-settings-faults', 'copy-limits', 'resaved')
    before = xc_export(XC, base.SOURCE, [], SECRET)
    expected_bytes, count = current_bytes(base.SOURCE, before)
    expected_histories = entry_histories(ET.fromstring(before))
    snapshots = []
    for name in ['copy-initial.kdbx', 'saved.kdbx', 'independent-saved.kdbx']:
        path = safe_file(CASE, name)
        source_header, source_kdf = algorithm_parameters(base.SOURCE.read_bytes())
        header, kdf = algorithm_parameters(path.read_bytes())
        if (header[2] != source_header[2] or header[3] != source_header[3]
            or {k: v for k, v in kdf.items() if k != b'S'} != {k: v for k, v in source_kdf.items() if k != b'S'}):
            raise RuntimeError('Cipher, compression or KDF configuration unexpectedly changed')
        xml = xc_export(XC, path, [], SECRET)
        tree = ET.fromstring(xml)
        if base.counts(tree) != state['source_counts'] or entry_histories(tree) != expected_histories:
            raise RuntimeError('Copy lost current/history payload or metadata counts')
        actual = [int(tree.findtext('Meta/' + key)) for key in ['HistoryMaxItems', 'HistoryMaxSize']]
        if actual != ([10, 6291456] if name == 'copy-initial.kdbx' else [4, 1048576]):
            raise RuntimeError('Copy initial or saved history policy differs')
        with tempfile.TemporaryDirectory(prefix='keeplune-settings-copy-attachments-') as temporary:
            xc_attachments(path, xml, [], SECRET, Path(temporary), expected_exports=count, expected_bytes=expected_bytes)
        snapshots.append({'file': name, 'sha256': digest(path), 'keepass_full_canonical': 'passed',
                          'xc_current_attachment_bytes': 'passed', 'history_counts_unchanged': True})
    receipt = {'synthetic_only': True, 'engine': state['engine'], 'scope': 'ux-copy', 'normalizer_changed': False,
               'old_model_sha256': base.SOURCE_SHA, 'original_source_external_sha256': EXTERNAL_SHA,
               'initial_copy_matches_old_model_semantically': True, 'original_source_unchanged': True,
               'snapshots': snapshots, 'snapshot_count': len(snapshots),
               'limits': ['GUI conflict/copy/reopen/input-retention observations are recorded separately',
                          'Reload choice is a separate branch and is not claimed by this copy receipt']}
    with (CASE / 'verification.json').open('x') as output:
        json.dump(receipt, output, indent=2)
        output.write('\n')
    return receipt


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=['prepare', 'verify'])
    args = parser.parse_args()
    result = prepare() if args.operation == 'prepare' else verify()
    print(json.dumps({'synthetic_only': True, 'operation': args.operation, 'passed': True,
                      'prepared': result.get('prepared'), 'snapshot_count': result.get('snapshot_count')}))
