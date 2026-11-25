#!/usr/bin/env python3
"""Prepare/verify three marked password-only typed-workspace cases, without building.

The separately queued Native cfg(test) exporter must use actual typed edit/create/add,
attachment staging and safe_save; this tool never invokes Cargo/Flutter/.NET build.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import uuid

import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap

from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_keepassxc import ROOT
from verify_preservation import check_algorithm_header
from verify_typed_master_password import digest, engine_record, safe_file

WORK = ROOT / 'target/typed-entry-workspace-interop'
MARKER = b'KEEPLUNE_SYNTHETIC_TYPED_ENTRY_WORKSPACE_V1\n'
CASES = ['edit', 'create', 'add']
CASE_MARKER = b'synthetic-only-v1\n'


def command(operation, case, *arguments):
    result = subprocess.run([str(SDK), str(DLL), operation, str(case), 'aes-aes', 'password', *arguments],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (WORK / 'independent.log').open('ab') as log:
        log.write((operation + ' ' + case.name + '\n').encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent workspace check failed; marked evidence retained')


def prepare():
    engine = engine_record()
    WORK.mkdir(mode=0o700, exist_ok=True)
    if WORK.is_symlink() or any(WORK.iterdir()):
        raise RuntimeError('Prepare requires a new empty fixed synthetic directory')
    with (WORK / '.marker').open('xb') as output:
        output.write(MARKER)
    cases = []
    for kind in CASES:
        case = WORK / kind
        case.mkdir(mode=0o700)
        with (case / '.keeplune-interop-fixture').open('xb') as output:
            output.write(CASE_MARKER)
        command('create-fields', case)
        command('workspace-targets', case)
        targets = json.loads(safe_file(case, 'targets.json').read_text())
        if set(targets) != {'entry_id', 'group_id'} or any(str(uuid.UUID(value)) != value for value in targets.values()):
            raise RuntimeError('Noncanonical independent target identity')
        check_algorithm_header((case / 'input.kdbx').read_bytes(), 'aes-aes')
        cases.append({'case': kind, 'source_sha256': {name: digest(safe_file(case, name)) for name in
                     ['input.kdbx', 'targets.json', '.keeplune-interop-fixture']}})
    state = {'synthetic_only': True, 'profile': 'aes-aes', 'credentials': 'password', 'engine': engine,
             'cases': cases, 'native_exporter_executed': False, 'gui_verified': False}
    with (WORK / 'state.json').open('x') as output:
        json.dump(state, output, indent=2)
        output.write('\n')
    return state


def unchanged(case, source):
    for name, expected in source['source_sha256'].items():
        if digest(safe_file(case, name)) != expected:
            raise RuntimeError('Independent source/target manifest changed')


def verify():
    if WORK.is_symlink() or safe_file(WORK, '.marker').read_bytes() != MARKER:
        raise RuntimeError('Fixed synthetic workspace marker missing')
    state = json.loads(safe_file(WORK, 'state.json').read_text())
    if engine_record() != state['engine']:
        raise RuntimeError('Independent engine differs from prepared engine')
    if [case['case'] for case in state['cases']] != CASES or (WORK / 'verification.json').exists():
        raise RuntimeError('Three cases required; existing verification may not be overwritten')
    results = []
    for source in state['cases']:
        kind = source['case']
        case = WORK / kind
        if case.is_symlink() or safe_file(case, '.keeplune-interop-fixture').read_bytes() != CASE_MARKER:
            raise RuntimeError('Unsafe case directory')
        unchanged(case, source)
        mapping = json.loads(safe_file(case, 'mapping.json').read_text())
        targets = json.loads(safe_file(case, 'targets.json').read_text())
        if (mapping['case'] != kind or mapping['phase'] != 'clean'
                or mapping['changed_revision'] != mapping['old_revision'] + 1
                or mapping['saved_revision'] != mapping['changed_revision']
                or str(uuid.UUID(mapping['entry_id'])) != mapping['entry_id']):
            raise RuntimeError('Typed acceptance/revision evidence differs')
        if (kind == 'create') == (mapping['entry_id'] == targets['entry_id']):
            raise RuntimeError('Typed authoritative entry identity differs')
        command('compare-workspace', case, kind)
        command('resave-workspace', case)
        command('compare-workspace', case, kind, 'resaved')
        snapshots = []
        attachment_counts = {'edit': 3, 'create': 4, 'add': 3}
        expected_bytes = {'shared.bin': bytes([0,1,255,7]), 'added.bin': bytes([9,0,253,44]),
                          'created.bin': bytes([9,0,253]), 'empty.bin': b''}
        for name in ['result.kdbx', 'independent-result.kdbx']:
            path = safe_file(case, name)
            check_algorithm_header(path.read_bytes(), 'aes-aes')
            xml = xc_export(XC, path, [], b'fixture-only\n')
            with tempfile.TemporaryDirectory(prefix='keeplune-typed-workspace-attachments-') as temporary:
                xc_attachments(path, xml, [], b'fixture-only\n', Path(temporary),
                               expected_exports=attachment_counts[kind], expected_bytes=expected_bytes)
            snapshots.append({'file': name, 'sha256': digest(path), 'keepass_full_canonical': 'passed',
                              'xc_reopen': 'passed', 'xc_current_attachment_bytes': 'passed',
                              'xc_current_attachment_exports': attachment_counts[kind]})
        unchanged(case, source)
        results.append({'case': kind, 'source_unchanged': True, 'snapshots': snapshots})
    receipt = {'synthetic_only': True, 'profile': 'aes-aes', 'credentials': 'password', 'engine': state['engine'],
               'native_exporter_executed': True, 'cases': results, 'case_count': len(results),
               'snapshot_count_including_independent_resaves': 2 * len(results), 'normalizer_changed': False,
               'gui_verified': False, 'limits': ['One AES/AES password-only profile; not the complete F2 credential/algorithm matrix',
               'Actual GUI and App Sandbox are separate; Native exporter uses synthetic platform callbacks',
               'KeePass full Canonical proves historical attachment bytes; XC exports current attachment bytes']}
    with (WORK / 'verification.json').open('x') as output:
        json.dump(receipt, output, indent=2)
        output.write('\n')
    return receipt


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=['prepare', 'verify'])
    arguments = parser.parse_args()
    result = prepare() if arguments.operation == 'prepare' else verify()
    print(json.dumps({'synthetic_only': True, 'operation': arguments.operation, 'passed': True,
                      'case_count': len(result['cases'])}))
