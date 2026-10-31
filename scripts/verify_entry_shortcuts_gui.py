#!/usr/bin/env python3
"""Prepare/verify synthetic GUI trash-only shortcut and inverse safe-write evidence.

No build or GUI calls. GUI must separately record forward/undo and disabled refusal.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_keepassxc import ROOT
from verify_typed_master_password import digest, engine_record, safe_file

WORK = ROOT / 'target/ui-acceptance/entry-shortcuts'
MARKER = b'KEEPLUNE_SYNTHETIC_ENTRY_SHORTCUTS_GUI_V1\n'


def command(operation, *arguments):
    result = subprocess.run([str(SDK), str(DLL), operation, str(WORK), 'aes-aes', 'password', *arguments],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (WORK / 'independent.log').open('ab') as log:
        log.write((operation + ' ' + ' '.join(arguments) + '\n').encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent shortcut check failed; marked evidence retained')


def new_copy(source, destination):
    with destination.open('xb') as output, source.open('rb') as input_file:
        shutil.copyfileobj(input_file, output)


def prepare():
    engine = engine_record()
    WORK.mkdir(mode=0o700, parents=True, exist_ok=True)
    if WORK.is_symlink() or any(WORK.iterdir()):
        raise RuntimeError('New empty fixed synthetic directory required')
    with (WORK / '.marker').open('xb') as output:
        output.write(MARKER)
    command('structural-seed')
    case = WORK / 'entry_trash'
    case.mkdir(mode=0o700)
    new_copy(WORK / 'input.kdbx', case / 'before.kdbx')
    new_copy(WORK / 'input.kdbx', WORK / 'Synthetic Entry Shortcuts.kdbx')
    new_copy(WORK / 'disabled-bin.kdbx', WORK / 'Synthetic Disabled Shortcuts.kdbx')
    with (case / 'mapping.json').open('x') as output:
        json.dump({'created_entry_ids': [], 'created_group_ids': []}, output)
    state = {'synthetic_only': True, 'profile': 'aes-aes', 'credentials': 'password', 'engine': engine,
             'source_sha256': {name: digest(safe_file(WORK, name)) for name in
                 ['input.kdbx', 'disabled-bin.kdbx', 'first-bin.kdbx', 'targets.json']},
             'gui_verified': False, 'enabled_gui_trash': False, 'enabled_gui_undo': False,
             'disabled_shortcut_rejected': False, 'disabled_no_permanent_delete_prompt': False}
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
    for field in ['enabled_gui_trash', 'enabled_gui_undo', 'disabled_shortcut_rejected', 'disabled_no_permanent_delete_prompt']:
        if state.get(field) is not True:
            raise RuntimeError('Actual GUI shortcut evidence is incomplete')
    for name, expected in state['source_sha256'].items():
        if digest(safe_file(WORK, name)) != expected:
            raise RuntimeError('Original synthetic source changed')
    if digest(safe_file(WORK, 'Synthetic Disabled Shortcuts.kdbx')) != state['source_sha256']['disabled-bin.kdbx']:
        raise RuntimeError('Disabled-bin shortcut changed the original cipher')
    case = WORK / 'entry_trash'
    if digest(safe_file(case, 'before.kdbx')) != state['source_sha256']['input.kdbx']:
        raise RuntimeError('Shortcut baseline differs from official seed')
    if digest(safe_file(WORK, 'Synthetic Entry Shortcuts.kdbx')) != digest(safe_file(case, 'undo.kdbx')):
        raise RuntimeError('Final GUI working copy differs from captured Undo result')
    before = xc_export(XC, case / 'before.kdbx', [], b'fixture-only\n')
    count = sum(len(e.findall('Binary')) for g in ET.fromstring(before).iter('Group') for e in g.findall('Entry'))
    snapshots = []
    for phase in ['forward', 'undo']:
        command('structural-compare', 'entry_trash', phase)
        command('structural-resave', 'entry_trash', phase)
        command('structural-compare', 'entry_trash', phase, 'resaved')
        for name in [phase + '.kdbx', 'independent-' + phase + '.kdbx']:
            path = safe_file(case, name)
            xml = xc_export(XC, path, [], b'fixture-only\n')
            with tempfile.TemporaryDirectory(prefix='keeplune-shortcut-attachments-') as temporary:
                xc_attachments(path, xml, [], b'fixture-only\n', Path(temporary), expected_exports=count)
            snapshots.append({'phase': phase, 'file': name, 'sha256': digest(path),
                              'keepass_full_canonical': 'passed', 'xc_current_attachment_bytes': 'passed'})
    for name, expected in state['source_sha256'].items():
        if digest(safe_file(WORK, name)) != expected:
            raise RuntimeError('Original source changed during verification')
    receipt = {'synthetic_only': True, 'engine': engine, 'snapshots': snapshots, 'snapshot_count': len(snapshots),
               'disabled_cipher_unchanged': True, 'normalizer_changed': False,
               'limits': ['GUI keyboard routing observations are recorded separately, not inferred from file comparison',
                          'One AES/AES password-only synthetic profile; not full F2 matrix',
                          'No permanent deletion is performed or authorized by this tool']}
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
