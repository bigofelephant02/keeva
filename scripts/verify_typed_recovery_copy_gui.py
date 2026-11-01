#!/usr/bin/env python3
"""Fixed two-source recovered-copy GUI acceptance; never builds or drives UI."""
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
WORK = ROOT / 'target/ui-acceptance/typed-recovery-copy65'
MARKER = b'KEEPLUNE_SYNTHETIC_TYPED_RECOVERY_COPY_V1\n'
PHASES = ['source', 'detached']
FLAGS = ['ordinary_unlock', 'accepted_draft_save_failed_original_unchanged',
         'retained_copy_path_selected', 'wrong_password_refused',
         'canceled_destination_keeps_draft', 'correct_typed_authentication',
         'copy_created', 'copied_unlock_and_cold_reopen', 'original_unchanged']


def command(operation, phase, *extra):
    result = subprocess.run([str(SDK), str(DLL), operation, str(WORK), 'aes-aes', 'password', phase, *extra],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (WORK / 'independent.log').open('ab') as log:
        log.write((operation + ' ' + phase + '\n').encode() + result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent recovered-copy comparison failed; scoped log retained')


def validate():
    base.no_links(WORK)
    if safe_file(WORK, '.marker').read_bytes() != MARKER or safe_file(WORK, '.keeplune-interop-fixture').read_bytes() != base.CASE_MARKER:
        raise RuntimeError('Fixed synthetic recovered-copy markers required')
    if digest(safe_file(WORK, 'input.kdbx')) != base.SOURCE_SHA or digest(base.SOURCE) != base.SOURCE_SHA:
        raise RuntimeError('Immutable rich baseline changed')


def prepare():
    base.no_links(WORK)
    base.no_links(base.SOURCE)
    if digest(base.SOURCE) != base.SOURCE_SHA:
        raise RuntimeError('Pinned rich input differs')
    if WORK.exists() and any(WORK.iterdir()):
        validate()
        if not (WORK / 'state.json').exists():
            raise RuntimeError('Existing evidence missing state')
        return {'prepared': str(WORK), 'existing': True}
    WORK.mkdir(parents=True, mode=0o700, exist_ok=True)
    (WORK / 'output').mkdir(mode=0o700)
    for name, data in [('.marker', MARKER), ('.keeplune-interop-fixture', base.CASE_MARKER)]:
        with (WORK / name).open('xb') as output:
            output.write(data)
    for name in ['input.kdbx', 'working-source.kdbx', 'working-detached.kdbx']:
        base.copy_new(base.SOURCE, WORK / name)
    tree = ET.fromstring(xc_export(XC, base.SOURCE, [], SECRET))
    state = {'synthetic_only': True, 'source_sha256': base.SOURCE_SHA, 'engine': engine_record(),
             'source_counts': base.counts(tree), 'gui': {phase: dict.fromkeys(FLAGS, False) for phase in PHASES},
             'paths': {'source': 'source-associated recovery', 'detached': 'detached recovery record'},
             'normalizer_changed': False,
             'prepared_at_utc': datetime.datetime.now(datetime.timezone.utc).isoformat()}
    with (WORK / 'state.json').open('x') as output:
        json.dump(state, output, indent=2)
        output.write('\n')
    return {'prepared': str(WORK), 'existing': False}


def verify():
    validate()
    state = json.loads(safe_file(WORK, 'state.json').read_text())
    if state['engine'] != engine_record() or (WORK / 'verification.json').exists():
        raise RuntimeError('Engine changed or receipt already exists')
    if set(state['gui']) != set(PHASES) or state.get('faults_restored') is not True:
        raise RuntimeError('Two observed source paths and restored faults required')
    for phase in PHASES:
        flags = state['gui'][phase]
        if set(flags) != set(FLAGS) or not all(value is True for value in flags.values()):
            raise RuntimeError('Required recovered-copy GUI observations incomplete')
        if digest(safe_file(WORK, 'working-' + phase + '.kdbx')) != base.SOURCE_SHA:
            raise RuntimeError('Original working ciphertext changed or missing source was not restored')
    if (WORK / 'output').stat().st_mode & 0o700 != 0o700:
        raise RuntimeError('Copy destination permissions not restored')
    before = xc_export(XC, base.SOURCE, [], SECRET)
    tree = ET.fromstring(before)
    expected_bytes, count = current_bytes(base.SOURCE, before)
    histories = entry_histories(tree)
    source_header, source_kdf = algorithm_parameters(base.SOURCE.read_bytes())
    snapshots = []
    for phase in PHASES:
        command('compare-typed-recovery-copy', phase)
        command('resave-typed-recovery-copy', phase)
        command('compare-typed-recovery-copy', phase, 'resaved')
        for name in ['output/' + phase + '-copy.kdbx', 'independent-' + phase + '.kdbx']:
            path = safe_file(WORK, name)
            header, kdf = algorithm_parameters(path.read_bytes())
            if header[2] != source_header[2] or header[3] != source_header[3] or {k: v for k, v in kdf.items() if k != b'S'} != {k: v for k, v in source_kdf.items() if k != b'S'}:
                raise RuntimeError('Cipher/compression/KDF changed')
            xml = xc_export(XC, path, [], SECRET)
            actual = ET.fromstring(xml)
            if base.counts(actual) != state['source_counts'] or entry_histories(actual) != histories:
                raise RuntimeError('Recovered-copy current or historical payload differs')
            with tempfile.TemporaryDirectory(prefix='keeplune-recovery-copy65-attachments-') as temporary:
                xc_attachments(path, xml, [], SECRET, Path(temporary), expected_exports=count, expected_bytes=expected_bytes)
            snapshots.append({'file': name, 'sha256': digest(path), 'complete_canonical': 'passed',
                              'xc_attachment_bytes': 'passed', 'all_history_and_metadata': 'passed',
                              'cipher_compression_kdf': 'passed'})
    receipt = {'synthetic_only': True, 'source_sha256': base.SOURCE_SHA, 'engine': state['engine'],
               'normalizer_changed': False, 'working_sources_unchanged': True,
               'expected_name_change_only': True, 'snapshots': snapshots,
               'snapshot_count': len(snapshots), 'gui_observations': state['gui']}
    with (WORK / 'verification.json').open('x') as output:
        json.dump(receipt, output, indent=2)
        output.write('\n')
    return receipt


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=['prepare', 'verify'])
    parser.add_argument('--candidate', choices=['65', '66'], default='65',
                        help='Owned fixed synthetic workspace; never selects arbitrary input')
    args = parser.parse_args()
    WORK = ROOT / ('target/ui-acceptance/typed-recovery-copy' + args.candidate)
    result = prepare() if args.operation == 'prepare' else verify()
    print(json.dumps({'synthetic_only': True, 'operation': args.operation, 'passed': True,
                      'prepared': result.get('prepared'), 'snapshot_count': result.get('snapshot_count')}))
