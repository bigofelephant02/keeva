#!/usr/bin/env python3
"""Isolated synthetic Core/Native saves under real App Sandbox grants.

This helper is never bundled with Keelune. The generated directory is the only
selection permitted. Two independent launches verify selection and cold restore.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import hashlib
import errno
import json
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import uuid

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / 'target/mac-core-save'
BUNDLE_ID = 'dev.keeplune.foundation.coresave'
APP = WORK / 'Keelune Core Save Harness.app'
STATE = WORK / 'state.json'


def run(args):
    subprocess.run([str(arg) for arg in args], cwd=ROOT, check=True)


def prepare():
    WORK.mkdir(parents=True, exist_ok=True)
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    run(['cargo', 'build', *cargo, '--locked', '--manifest-path', 'foundation/fixture_bridge/Cargo.toml', '--target-dir', 'target/fixture-bridge'])
    executable = APP / 'Contents/MacOS/CoreSaveHarness'
    executable.parent.mkdir(parents=True, exist_ok=True)
    run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
         ROOT/'native/apple/FileAccess.swift', ROOT/'native/apple/WriteDirectoryAccess.swift',
         ROOT/'foundation/fixture_bridge/WriteTransactionBinding.swift', ROOT/'foundation/harness/core_save_grant_app.swift',
         '-I', ROOT/'foundation/fixture_bridge/include', ROOT/'target/fixture-bridge/debug/libkeeplune_fixture_bridge.a', '-o', executable])
    (APP/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': BUNDLE_ID, 'CFBundleName': 'Keelune Core Save Harness',
        'CFBundleExecutable': 'CoreSaveHarness', 'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '0.1'}))
    entitlements = WORK/'entitlements.plist'
    entitlements.write_bytes(plistlib.dumps({'com.apple.security.app-sandbox': True,
        'com.apple.security.files.user-selected.read-write': True, 'com.apple.security.files.bookmarks.app-scope': True}))
    run(['codesign', '--force', '--sign', '-', '--entitlements', entitlements, '--identifier', BUNDLE_ID, APP])
    run(['codesign', '--verify', '--strict', APP])
    run_id = str(uuid.uuid4())
    directory = WORK/'fixtures'/run_id
    directory.mkdir(parents=True, mode=0o700)
    (directory/'.synthetic-workspace').write_bytes(b'Keeplune synthetic storage workspace v1\n')
    os.chmod(directory/'.synthetic-workspace', 0o600)
    run(['cargo', 'run', *cargo, '--locked', '-p', 'vault_kdbx', '--features', 'dev-fixtures', '--example', 'make_fixture', '--', directory/'vault.kdbx'])
    os.chmod(directory/'vault.kdbx', 0o600)
    saved = {'run_id': run_id, 'directory': str(directory), 'source_sha256': hashlib.sha256((directory/'vault.kdbx').read_bytes()).hexdigest()}
    STATE.write_text(json.dumps(saved, indent=2)+'\n')
    print(json.dumps({'prepared': True, 'app': str(APP), 'synthetic_directory': str(directory)}))


def state():
    saved = json.loads(STATE.read_text())
    directory = Path(saved['directory'])
    if directory.parent != WORK/'fixtures' or directory.name != saved['run_id'] or directory.is_symlink():
        raise SystemExit('Refuse unknown synthetic workspace')
    if (directory/'.synthetic-workspace').read_bytes() != b'Keeplune synthetic storage workspace v1\n':
        raise SystemExit('Synthetic marker changed')
    return saved


def valid_result(result, phase, run_id):
    required = {'bookmark_scope_opened', 'scoped_commit_and_backup_verified',
                'revocation_observed', 'dirty_regrant_committed', 'reopen_and_lock_verified'}
    return (isinstance(result, dict)
            and result.get('schema_version') == 2
            and result.get('run_id') == run_id and result.get('phase') == phase
            and result.get('passed') is True
            and result.get('outside_write_denied_before_grant') is True
            and type(result.get('negative_probe_errno')) is int
            and result['negative_probe_errno'] in (errno.EACCES, errno.EPERM)
            and result.get('scoped_core_edit_commit_backup_reopen') is True
            and result.get('synchronous_revoke_dirty_preserving_regrant') is True
            and isinstance(result.get('observations'), list)
            and all(isinstance(value, str) for value in result['observations'])
            and required.issubset(result['observations'])
            and result.get('last_stage') == 'reopen_and_lock_verified'
            and result.get('failure_line') is None)


def collect():
    saved = state()
    support = WORK / 'reports'
    results = {}
    for phase in ['select', 'restore']:
        report = support/(saved['run_id']+'-'+phase+'.json')
        if report.exists():
            results[phase] = json.loads(report.read_text())
    passed = set(results) == {'select', 'restore'} and all(valid_result(result, phase, saved['run_id']) for phase, result in results.items())
    evidence = {'status': 'passed' if passed else 'incomplete_or_failed', 'synthetic': True,
        'signing': 'ad-hoc App Sandbox; not Developer ID or Credential Provider', 'results': results,
        'source_sha256': saved['source_sha256'], 'final_sha256': hashlib.sha256((Path(saved['directory'])/'vault.kdbx').read_bytes()).hexdigest(),
        'limits': ['explicit registry revocation, not OS permission-removal detection', 'no physical power loss, full disk, hostile noncooperating writer or production save approval']}
    (WORK/'evidence.json').write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps(evidence))
    if not passed:
        raise SystemExit(1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['prepare', 'select', 'restore', 'collect'])
    args = parser.parse_args()
    if args.phase == 'prepare':
        prepare()
    elif args.phase == 'collect':
        collect()
    else:
        saved = state()
        reports = WORK / 'reports'
        reports.mkdir(exist_ok=True)
        report = reports / (saved['run_id'] + '-' + args.phase + '.json')
        if report.exists():
            raise SystemExit('Report already exists for this run/phase; prepare a fresh run')
        run(['open', '-W', '-n', APP, '--stdout', report, '--stderr', reports / (saved['run_id'] + '-' + args.phase + '.stderr'), '--args', args.phase, saved['directory'], saved['run_id'], saved['source_sha256']])


if __name__ == '__main__':
    main()
