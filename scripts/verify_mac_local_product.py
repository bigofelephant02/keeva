#!/usr/bin/env python3
"""Formal Native/Swift recovery and saves under real App Sandbox grants.

This helper is never bundled with Keeplune. The generated directory is the only
selection permitted. Two independent launches verify selection and cold restore.
"""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS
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
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / 'target/mac-local-product'
BUNDLE_ID = 'dev.keeplune.acceptance.localproduct'
APP = WORK / 'Keeplune Local Product Harness.app'
STATE = WORK / 'state.json'


def run(args):
    subprocess.run([str(arg) for arg in args], cwd=ROOT, check=True)


def prepare(credential_mode="password", *, stage_probe=False):
    WORK.mkdir(parents=True, exist_ok=True)
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    features = 'local-product,acceptance-storage-probe' if stage_probe else 'local-product'
    target = 'target/acceptance-stage-probe' if stage_probe else 'target/local-product'
    swift_flags = ['-D', 'STORAGE_STAGE_PROBE', '-I', ROOT/'foundation/acceptance_probe/include'] if stage_probe else []
    run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_native', '--features', features, '--release', '--target-dir', target])
    executable = APP / 'Contents/MacOS/LocalProductHarness'
    executable.parent.mkdir(parents=True, exist_ok=True)
    run(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS, *swift_flags, '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
         ROOT/'native/apple/FileAccess.swift', ROOT/'native/apple/WriteDirectoryAccess.swift',
         ROOT/'native/apple/ReadSourceBinding.swift', ROOT/'native/apple/LocalWriteBinding.swift',
         ROOT/'native/apple/RecoveryWorkspace.swift', ROOT/'foundation/harness/legacy_recovery_retirement.swift', ROOT/'foundation/harness/legacy_saved_recovery_cleanup.swift', ROOT/'foundation/harness/legacy_editing_authorization.swift',
         ROOT/'foundation/harness/local_product_grant_app.swift',
         '-I', ROOT/'crates/vault_native/include', ROOT/target/'release/libvault_native.a', '-o', executable])
    (APP/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': BUNDLE_ID, 'CFBundleName': 'Keeplune Local Product Harness',
        'CFBundleExecutable': 'LocalProductHarness', 'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '0.1'}))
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
    fixture_args = [] if credential_mode == 'password' else [credential_mode]
    run(['cargo', 'run', *cargo, '--locked', '-p', 'vault_kdbx', '--features', 'dev-fixtures', '--example', 'make_fixture', '--', directory/'vault.kdbx', *fixture_args])
    os.chmod(directory/'vault.kdbx', 0o600)
    if stage_probe:
        os.symlink('vault.kdbx', directory/'synthetic-link.kdbx')
    saved = {'credential_mode': credential_mode, 'run_id': run_id, 'directory': str(directory), 'source_sha256': hashlib.sha256((directory/'vault.kdbx').read_bytes()).hexdigest()}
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


def valid_result(result, phase, run_id, credential_mode="password"):
    required = ['private_workspace_opened', 'bookmarks_restored']
    required += (['dirty_draft_written_locked'] if phase == 'select' else
                 ['wrong_credentials_rejected', 'cold_draft_restored', 'save_committed', 'independent_native_reopen', 'revoke_regrant', 'recovery_retired'])
    return (isinstance(result, dict) and result.get('schema_version') == 3
            and result.get('credential_mode') == credential_mode
            and result.get('run_id') == run_id and result.get('phase') == phase
            and result.get('passed') is True and result.get('synthetic_only') is True
            and result.get('outside_write_denied_before_scope') is True
            and type(result.get('negative_probe_errno')) is int
            and result['negative_probe_errno'] in (errno.EACCES, errno.EPERM)
            and result.get('observations') == required
            and result.get('last_stage') == required[-1]
            and result.get('formal_native_and_production_swift') is True
            and result.get('private_container_and_persistent_source') is True
            and (phase != 'restore' or (result.get('cold_draft_reauthentication_and_save') is True
                                       and result.get('explicit_retirement_preserves_original') is True))
            and result.get('failure_line') is None and result.get('native_failure_status') is None)


def collect():
    saved = state()
    support = WORK / 'reports'
    results = {}
    for phase in ['select', 'restore']:
        report = support/(saved['run_id']+'-'+phase+'.json')
        if report.exists():
            results[phase] = json.loads(report.read_text())
    passed = set(results) == {'select', 'restore'} and all(valid_result(result, phase, saved['run_id'], saved['credential_mode']) for phase, result in results.items())
    evidence = {'credential_mode': saved['credential_mode'], 'status': 'passed' if passed else 'incomplete_or_failed', 'synthetic': True,
        'signing': 'ad-hoc App Sandbox; not Developer ID or Credential Provider', 'results': results,
        'source_sha256': saved['source_sha256'], 'final_sha256': hashlib.sha256((Path(saved['directory'])/'vault.kdbx').read_bytes()).hexdigest(),
        'limits': ['explicit registry revocation, not OS permission-removal detection', 'no physical power loss, full disk, hostile noncooperating writer or main product GUI acceptance']}
    (WORK/'evidence.json').write_text(json.dumps(evidence, indent=2)+'\n')
    (WORK/('evidence-' + saved['credential_mode'] + '.json')).write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps(evidence))
    if not passed:
        raise SystemExit(1)


def collect_matrix(cli):
    matrix_path = WORK / 'matrix-evidence.json'
    matrix_path.write_text(json.dumps({'status': 'incomplete', 'synthetic_only': True}) + '\n')
    cases = []
    for mode in ['password', 'combo', 'keyfile-only', 'empty-combo']:
        evidence = json.loads((WORK / ('evidence-' + mode + '.json')).read_text())
        results = evidence.get('results', {})
        run_id = results.get('select', {}).get('run_id', '')
        if str(uuid.UUID(run_id)) != run_id or set(results) != {'select', 'restore'}:
            raise SystemExit('Invalid matrix run identity')
        if evidence.get('credential_mode') != mode or evidence.get('status') != 'passed' or not all(
                valid_result(result, phase, run_id, mode) for phase, result in results.items()):
            raise SystemExit('Incomplete Native credential case: ' + mode)
        root = WORK / 'fixtures' / run_id
        if root.is_symlink() or (root / '.synthetic-workspace').read_bytes() != b'Keeplune synthetic storage workspace v1\n':
            raise SystemExit('Unknown matrix fixture')
        database = root / 'vault.kdbx'
        before = hashlib.sha256(database.read_bytes()).hexdigest()
        if before != evidence['final_sha256']:
            raise SystemExit('Matrix output changed before independent verification')
        auth = [] if mode == 'password' else ['-k', str(root / 'vault.keyx')]
        if mode == 'keyfile-only':
            auth += ['--no-password']
        secret = b'\n' if mode in ['keyfile-only', 'empty-combo'] else b'fixture-only\n'
        result = subprocess.run([str(cli), 'export', '-f', 'xml', *auth, str(database)],
                                input=secret, capture_output=True, timeout=60)
        if result.returncode:
            raise SystemExit('Independent client failed: ' + mode)
        try:
            model = ET.fromstring(result.stdout)
            values = [entry.findtext('String[Key="Title"]/Value') for entry in model.findall('Root/Group/Entry')]
        except ET.ParseError:
            raise SystemExit('Invalid independent export: ' + mode)
        if 'synthetic-cold-recovery' not in values or 'synthetic-explicit-discard' in values:
            raise SystemExit('Independent saved/discarded state mismatch: ' + mode)
        if hashlib.sha256(database.read_bytes()).hexdigest() != before:
            raise SystemExit('Independent read modified the database')
        evidence.update(independent_keepassxc_reopen=True, independent_saved_title_verified=True,
                        discarded_title_not_persisted=True, independent_read_unchanged=True)
        cases.append(evidence)
    matrix = {'status': 'passed', 'synthetic_only': True, 'cases': cases,
              'limits': ['KDBX 4.1 with explicit development AES KDF fixture only',
                         'no real Sandbox ENOSPC, crash/power-loss matrix, main Flutter GUI or full F2 release approval']}
    (WORK / 'matrix-evidence.json').write_text(json.dumps(matrix, indent=2) + '\n')
    print(json.dumps({'status': 'passed', 'credential_cases': len(cases), 'independent_client': 'KeePassXC'}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['prepare', 'select', 'restore', 'collect', 'collect-matrix'])
    parser.add_argument('--credential-mode', choices=['password', 'combo', 'keyfile-only', 'empty-combo'], default='password')
    parser.add_argument('--keepassxc', type=Path, default=Path('/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli'))
    args = parser.parse_args()
    if args.phase == 'prepare':
        prepare(args.credential_mode)
    elif args.phase == 'collect-matrix':
        collect_matrix(args.keepassxc)
    elif args.phase == 'collect':
        collect()
    else:
        saved = state()
        reports = WORK / 'reports'
        reports.mkdir(exist_ok=True)
        report = reports / (saved['run_id'] + '-' + args.phase + '.json')
        if report.exists():
            raise SystemExit('Report exists; prepare a fresh run')
        run(['open', '-W', '-n', APP, '--stdout', report, '--stderr', reports / (saved['run_id'] + '-' + args.phase + '.stderr'), '--args', args.phase, saved['directory'], saved['run_id'], saved['source_sha256'], saved['credential_mode']])


if __name__ == '__main__':
    main()
