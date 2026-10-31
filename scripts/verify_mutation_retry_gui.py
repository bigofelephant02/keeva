#!/usr/bin/env python3
"""Synthetic group-rename candidate/save retry GUI evidence, without building or GUI."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_keepassxc import ROOT
from verify_typed_master_password import digest, engine_record, safe_file
from verify_entry_shortcuts_gui import new_copy

WORK = ROOT / 'target/ui-acceptance/mutation-save-retry'
MARKER = b'KEEPLUNE_SYNTHETIC_MUTATION_SAVE_RETRY_GUI_V1\n'


def command(operation, *arguments):
    result = subprocess.run([str(SDK), str(DLL), operation, str(WORK), 'aes-aes', 'password', *arguments],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (WORK / 'independent.log').open('ab') as log:
        log.write((operation + ' ' + ' '.join(arguments) + '\n').encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent save-retry check failed; marked evidence retained')


def prepare():
    engine = engine_record()
    WORK.mkdir(mode=0o700, parents=True, exist_ok=True)
    if WORK.is_symlink() or any(WORK.iterdir()):
        raise RuntimeError('New empty fixed synthetic directory required')
    with (WORK / '.marker').open('xb') as output:
        output.write(MARKER)
    command('structural-seed')
    case = WORK / 'group_rename'
    case.mkdir(mode=0o700)
    new_copy(WORK / 'input.kdbx', case / 'before.kdbx')
    new_copy(WORK / 'input.kdbx', WORK / 'Synthetic Mutation Retry.kdbx')
    with (case / 'mapping.json').open('x') as output:
        json.dump({'created_entry_ids': [], 'created_group_ids': []}, output)
    state = {'synthetic_only': True, 'profile': 'aes-aes', 'credentials': 'password', 'engine': engine,
             'source_sha256': {name: digest(safe_file(WORK, name)) for name in
                 ['input.kdbx', 'disabled-bin.kdbx', 'first-bin.kdbx', 'targets.json']},
             'gui_verified': False, 'candidate_accepted_before_save_failure': False,
             'failure_kept_original_cipher': False, 'retry_saved_without_restaging': False}
    with (WORK / 'state.json').open('x') as output:
        json.dump(state, output, indent=2)
        output.write('\n')
    return state


def verify():
    if WORK.is_symlink() or safe_file(WORK, '.marker').read_bytes() != MARKER:
        raise RuntimeError('Fixed synthetic marker missing')
    state = json.loads(safe_file(WORK, 'state.json').read_text())
    engine = engine_record()
    if engine != state['engine'] or (WORK / 'verification.json').exists():
        raise RuntimeError('Engine changed or completed verification already exists')
    for field in ['candidate_accepted_before_save_failure', 'failure_kept_original_cipher', 'retry_saved_without_restaging']:
        if state.get(field) is not True:
            raise RuntimeError('Actual GUI retry evidence is incomplete')
    for name, expected in state['source_sha256'].items():
        if digest(safe_file(WORK, name)) != expected:
            raise RuntimeError('Original synthetic source changed')
    case = WORK / 'group_rename'
    if digest(safe_file(case, 'before.kdbx')) != state['source_sha256']['input.kdbx']:
        raise RuntimeError('Retry baseline differs from official seed')
    if digest(safe_file(WORK, 'Synthetic Mutation Retry.kdbx')) != digest(safe_file(case, 'forward.kdbx')):
        raise RuntimeError('GUI working copy differs from captured saved result')
    before = xc_export(XC, case / 'before.kdbx', [], b'fixture-only\n')
    count = sum(len(e.findall('Binary')) for g in ET.fromstring(before).iter('Group') for e in g.findall('Entry'))
    command('structural-compare', 'group_rename', 'forward')
    command('structural-resave', 'group_rename', 'forward')
    command('structural-compare', 'group_rename', 'forward', 'resaved')
    snapshots = []
    for name in ['forward.kdbx', 'independent-forward.kdbx']:
        path = safe_file(case, name)
        xml = xc_export(XC, path, [], b'fixture-only\n')
        with tempfile.TemporaryDirectory(prefix='keeplune-mutation-retry-attachments-') as temporary:
            xc_attachments(path, xml, [], b'fixture-only\n', Path(temporary), expected_exports=count)
        snapshots.append({'file': name, 'sha256': digest(path), 'keepass_full_canonical': 'passed',
                          'xc_current_attachment_bytes': 'passed'})
    receipt = {'synthetic_only': True, 'engine': engine, 'snapshots': snapshots, 'snapshot_count': len(snapshots),
               'source_unchanged': True, 'normalizer_changed': False,
               'limits': ['Candidate acceptance/failure/retry observations require separate actual GUI evidence',
                          'Full Canonical proves exactly one intended metadata result; does not alone count attempted callbacks',
                          'One AES/AES password synthetic profile; not a complete F2 matrix']}
    with (WORK / 'verification.json').open('x') as output:
        json.dump(receipt, output, indent=2)
        output.write('\n')
    return receipt


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=['prepare', 'verify'])
    args = parser.parse_args()
    result = prepare() if args.operation == 'prepare' else verify()
    print(json.dumps({'synthetic_only': True, 'operation': args.operation, 'passed': True,
                      'snapshot_count': result.get('snapshot_count')}))
