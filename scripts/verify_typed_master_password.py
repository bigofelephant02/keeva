#!/usr/bin/env python3
"""Independent typed password-only replacement checks on four marked synthetic inputs.

Only prepare/verify: never builds or invokes Cargo, Flutter, Swift or .NET build.
The separately queued cfg(test) Native exporter performs the actual typed operation.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap

from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments
from verify_keepassxc import ROOT
from verify_preservation import check_algorithm_header

WORK = ROOT / 'target/typed-master-password-interop'
MARKER = b'KEEPLUNE_SYNTHETIC_TYPED_MASTER_PASSWORD_V1\n'
CASE_MARKER = b'synthetic-only-v1\n'
MODES = ['password', 'combo', 'keyfile', 'empty-combo']
SOURCES = sorted((ROOT / 'foundation/interop/keepass').glob('*.cs')) + [ROOT / 'foundation/interop/keepass/EngineProbe.csproj']


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def engine_record():
    if not DLL.is_file() or DLL.stat().st_mtime_ns < max(p.stat().st_mtime_ns for p in SOURCES):
        raise RuntimeError('Current independent engine must be built separately; stale DLL refused')
    return {'assembly_sha256': digest(DLL), 'sources': {str(p.relative_to(ROOT)): digest(p) for p in SOURCES}}


def marked():
    if WORK.is_symlink() or not WORK.is_dir() or (WORK / '.marker').is_symlink() or (WORK / '.marker').read_bytes() != MARKER:
        raise RuntimeError('Fixed synthetic workspace marker missing')
    for mode in MODES:
        case = WORK / mode
        if case.is_symlink() or not case.is_dir() or (case / '.keeplune-interop-fixture').is_symlink() or (case / '.keeplune-interop-fixture').read_bytes() != CASE_MARKER:
            raise RuntimeError('Synthetic case marker missing')


def run_engine(operation, case, mode, *arguments):
    result = subprocess.run([str(SDK), str(DLL), operation, str(case), 'aes-aes', mode, *arguments],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (WORK / 'independent.log').open('ab') as log:
        log.write((operation + ' ' + mode + '\n').encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent credential check failed; evidence retained in marked workspace')


def authentication_refused(returncode, stdout, stderr):
    """Known authentication diagnostics only; never treat arbitrary IO failure as refusal."""
    markers = [b'Invalid credentials', b'HMAC mismatch', 'HMAC 不匹配'.encode('utf-8')]
    return returncode != 0 and b'<KeePassFile' not in stdout and any(marker in stderr for marker in markers)


def prepare():
    record = engine_record()
    WORK.mkdir(mode=0o700, exist_ok=True)
    if WORK.is_symlink() or any(WORK.iterdir()):
        raise RuntimeError('Prepare requires a new empty fixed synthetic workspace')
    with (WORK / '.marker').open('xb') as output:
        output.write(MARKER)
    cases = []
    for mode in MODES:
        case = WORK / mode
        case.mkdir(mode=0o700)
        with (case / '.keeplune-interop-fixture').open('xb') as output:
            output.write(CASE_MARKER)
        with (case / 'changed.keyx').open('xb') as output:
            output.write(bytes([19]) * 32)
        run_engine('create', case, mode)
        check_algorithm_header((case / 'input.kdbx').read_bytes(), 'aes-aes')
        source_hashes = {p.name: digest(p) for p in case.iterdir() if p.is_file()}
        cases.append({'old_mode': mode, 'source_sha256': source_hashes})
    state = {'synthetic_only': True, 'profile': 'aes-aes', 'new_mode': 'password', 'engine': record,
             'cases': cases, 'native_exporter_executed': False, 'gui_verified': False,
             'scope': 'Independent rich KeePass inputs; typed Native exporter must execute separately'}
    with (WORK / 'state.json').open('x') as output:
        json.dump(state, output, indent=2)
        output.write('\n')
    return state


def safe_file(case, relative):
    path = Path(relative)
    if path.is_absolute() or not path.parts or any(part in ['.', '..'] for part in path.parts):
        raise RuntimeError('Invalid Native evidence path')
    result = case
    for part in path.parts:
        result = result / part
        if result.is_symlink():
            raise RuntimeError('Symlink Native evidence refused')
    if not result.is_file():
        raise RuntimeError('Native evidence file missing')
    return result


def unchanged(case, hashes):
    for name, expected in hashes.items():
        if digest(safe_file(case, name)) != expected:
            raise RuntimeError('Independent synthetic source changed')


def verify():
    marked()
    record = engine_record()
    state = json.loads(safe_file(WORK, 'state.json').read_text())
    if [case['old_mode'] for case in state['cases']] != MODES:
        raise RuntimeError('Four fixed synthetic cases are required')
    if record != state['engine']:
        raise RuntimeError('Independent engine changed after prepare; do not overwrite existing evidence')
    if (WORK / 'verification.json').exists():
        raise RuntimeError('Completed verification evidence already exists; no overwrite')
    results = []
    for source in state['cases']:
        mode = source['old_mode']
        if mode not in MODES:
            raise RuntimeError('Unknown synthetic mode')
        case = WORK / mode
        unchanged(case, source['source_sha256'])
        mapping = json.loads(safe_file(case, 'mapping.json').read_text())
        if (mapping['phase'] != 'clean' or mapping['changed_revision'] != mapping['saved_revision']
                or mapping['changed_revision'] != mapping['old_revision'] + 1 or mapping.get('old_key_rejected') is not True):
            raise RuntimeError('Typed change was not durably saved exactly in a clean state')
        backup = safe_file(case, mapping['backup_file'])
        if digest(backup) != source['source_sha256']['input.kdbx']:
            raise RuntimeError('Mandatory high-risk snapshot differs from original cipher')
        changed = safe_file(case, 'changed.kdbx')
        run_engine('compare-credentials', case, mode, 'password', '1')
        run_engine('resave-credentials', case, mode, 'password', '1')
        run_engine('compare-credentials', case, mode, 'password', '1', 'resaved')
        snapshots = []
        for path in [changed, safe_file(case, 'independent-changed.kdbx')]:
            check_algorithm_header(path.read_bytes(), 'aes-aes')
            xml = xc_export(XC, path, [], b'changed-synthetic-only\n')
            with tempfile.TemporaryDirectory(prefix='keeplune-typed-password-attachments-') as temporary:
                xc_attachments(path, xml, [], b'changed-synthetic-only\n', Path(temporary))
            # A successful new-key reopen above is required before interpreting an
            # HMAC diagnostic; verify identical cipher before/after the old-key probe.
            before_probe = digest(path)
            old_secret, old_auth, _ = authentication(mode, case)
            refused = subprocess.run([XC, 'export', *old_auth, str(path)], input=old_secret,
                                     capture_output=True, timeout=90)
            if digest(path) != before_probe:
                raise RuntimeError('Cipher changed during old-key authentication probe')
            if not authentication_refused(refused.returncode, refused.stdout, refused.stderr):
                raise RuntimeError('Old-key refusal did not establish an authentication failure')
            snapshots.append({'file': path.name, 'sha256': digest(path), 'keepass_full_canonical': 'passed',
                              'xc_new_password_reopen': 'passed', 'xc_old_composite_key_rejected': True,
                              'xc_current_attachment_bytes': 'passed'})
        unchanged(case, source['source_sha256'])
        results.append({'old_mode': mode, 'new_mode': 'password', 'mandatory_snapshot_matches_before': True,
                        'source_unchanged': True, 'snapshots': snapshots})
    receipt = {'synthetic_only': True, 'profile': 'aes-aes', 'engine': record, 'native_exporter_executed': True,
               'case_count': len(results), 'snapshot_count_including_independent_resaves': sum(len(c['snapshots']) for c in results),
               'cases': results, 'normalizer_changed': False, 'gui_verified': False,
               'limits': ['cfg(test) Native exporter uses synthetic platform callbacks; actual credential GUI and App Sandbox separate',
                          'Four current credential modes become password-only; not all16 mode transitions or all algorithm profiles',
                          'Existing independent resave standard-field protection normalization is unchanged']}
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
                      'case_count': result.get('case_count', len(result['cases']))}))
