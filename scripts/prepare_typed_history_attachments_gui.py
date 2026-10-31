#!/usr/bin/env python3
"""Prepare one official-KeePass synthetic history/attachment paging GUI fixture; never builds/runs GUI."""
import json
import shutil
import subprocess
from pathlib import Path

from verify_keepass_preservation import SDK, DLL
from verify_keepassxc import ROOT
from verify_typed_master_password import digest, engine_record

WORK = ROOT / 'target/ui-acceptance/typed-history-attachments'
MARKER = b'KEEPLUNE_SYNTHETIC_TYPED_HISTORY_ATTACHMENTS_GUI_V1\n'


def prepare():
    engine = engine_record()
    WORK.mkdir(mode=0o700, parents=True, exist_ok=True)
    if WORK.is_symlink() or any(WORK.iterdir()):
        raise RuntimeError('A new empty fixed synthetic directory is required')
    for name, data in [('.marker', MARKER), ('.keeplune-interop-fixture', b'synthetic-only-v1\n')]:
        with (WORK / name).open('xb') as output:
            output.write(data)
    result = subprocess.run([str(SDK), str(DLL), 'create-history-attachments-gui', str(WORK), 'aes-aes', 'password'],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (WORK / 'construction.log').open('xb') as output:
        output.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent paging construction failed; marked evidence retained')
    working = WORK / 'Synthetic History Attachments.kdbx'
    with working.open('xb') as output, (WORK / 'input.kdbx').open('rb') as source:
        shutil.copyfileobj(source, output)
    state = {'synthetic_only': True, 'profile': 'aes-aes', 'credentials': 'password', 'engine': engine,
             'source_sha256': digest(WORK / 'input.kdbx'), 'working_sha256': digest(working),
             'targets_sha256': digest(WORK / 'targets.json'), 'history_count': 102, 'attachment_count': 103,
             'gui_verified': False, 'field_values_recorded': False,
             'scope': 'Rich official KeePass KDBX with 102 histories and 103 current attachments; actual GUI validation remains separate'}
    with (WORK / 'state.json').open('x') as output:
        json.dump(state, output, indent=2)
        output.write('\n')
    return state


if __name__ == '__main__':
    result = prepare()
    print(json.dumps({'synthetic_only': True, 'prepared': True, 'gui_verified': False,
                      'source_sha256': result['source_sha256']}))
