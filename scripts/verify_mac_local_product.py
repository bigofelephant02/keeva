#!/usr/bin/env python3
"""Formal Native/Swift recovery and saves under real App Sandbox grants.

This helper is never bundled with Keeplune. The generated directory is the only
selection permitted. Two independent launches verify selection and cold restore.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import uuid

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / 'target/mac-local-product'
BUNDLE_ID = 'dev.keeplune.acceptance.localproduct'
APP = WORK / 'Keeplune Local Product Harness.app'
STATE = WORK / 'state.json'


def run(args):
    subprocess.run([str(arg) for arg in args], cwd=ROOT, check=True)


def prepare():
    WORK.mkdir(parents=True, exist_ok=True)
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_native', '--features', 'local-product', '--release', '--target-dir', 'target/local-product'])
    executable = APP / 'Contents/MacOS/LocalProductHarness'
    executable.parent.mkdir(parents=True, exist_ok=True)
    run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
         ROOT/'native/apple/FileAccess.swift', ROOT/'native/apple/WriteDirectoryAccess.swift',
         ROOT/'native/apple/ReadSourceBinding.swift', ROOT/'native/apple/LocalWriteBinding.swift',
         ROOT/'native/apple/RecoveryWorkspace.swift', ROOT/'foundation/harness/local_product_grant_app.swift',
         '-I', ROOT/'crates/vault_native/include', ROOT/'target/local-product/release/libvault_native.a', '-o', executable])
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


def collect():
    saved = state()
    support = Path.home()/f'Library/Containers/{BUNDLE_ID}/Data/Library/Application Support'
    results = {}
    for phase in ['select', 'restore']:
        report = support/(saved['run_id']+'-'+phase+'.json')
        if report.exists():
            results[phase] = json.loads(report.read_text())
    passed = set(results) == {'select', 'restore'} and all(result.get('passed') for result in results.values())
    evidence = {'status': 'passed' if passed else 'incomplete_or_failed', 'synthetic': True,
        'signing': 'ad-hoc App Sandbox; not Developer ID or Credential Provider', 'results': results,
        'source_sha256': saved['source_sha256'], 'final_sha256': hashlib.sha256((Path(saved['directory'])/'vault.kdbx').read_bytes()).hexdigest(),
        'limits': ['explicit registry revocation, not OS permission-removal detection', 'no physical power loss, full disk, hostile noncooperating writer or main product GUI acceptance']}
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
        run(['open', '-W', '-n', APP, '--args', args.phase, saved['directory'], saved['run_id'], saved['source_sha256']])


if __name__ == '__main__':
    main()
