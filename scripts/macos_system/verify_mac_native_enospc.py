#!/usr/bin/env python3
"""Internal formal Native save on a bounded APFS image with real Sandbox grants."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import argparse
import errno
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import sys
import tempfile
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / 'target/mac-native-enospc'
APP = WORK / 'Keelune Sandbox Disk Full Harness.app'
BUNDLE_ID = 'dev.keeplune.acceptance.enospc'
STATE = WORK / 'state.json'
STAGES = ['dirty_draft_accepted', 'selected_small_volume_full', 'save_failed_source_and_dirty_preserved',
          'space_released_and_reconciled', 'same_native_save_retry_and_reopen_passed']


def run(args, **kwargs):
    return subprocess.run([str(arg) for arg in args], cwd=ROOT, check=True, **kwargs)


def prepare():
    WORK.mkdir(parents=True, exist_ok=True)
    if STATE.exists() and os.path.ismount(json.loads(STATE.read_text())['directory']):
        raise SystemExit('Clean up the previous test mount first')
    space = os.statvfs(WORK)
    if space.f_bavail * space.f_frsize < 512 * 1024 * 1024:
        raise SystemExit('Insufficient host headroom for the bounded test image')
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_native', '--features', LEGACY_WRITE_FEATURE, '--release', '--target-dir', LEGACY_WRITE_TARGET])
    executable = APP / 'Contents/MacOS/DiskFullHarness'
    executable.parent.mkdir(parents=True, exist_ok=True)
    sources = ['FileAccess.swift', 'WriteDirectoryAccess.swift', 'ReadSourceBinding.swift', 'LocalWriteBinding.swift', 'RecoveryWorkspace.swift']
    run(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS, '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
         *[ROOT/'native/apple'/name for name in sources], ROOT/'foundation/harness/legacy_editing_authorization.swift', ROOT/'foundation/harness/native_enospc_grant_app.swift',
         '-I', ROOT/'crates/vault_native/include', ROOT/LEGACY_WRITE_TARGET/'release/libvault_native.a', '-o', executable])
    (APP/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': BUNDLE_ID,
        'CFBundleName': 'Keelune Sandbox Disk Full Harness', 'CFBundleExecutable': 'DiskFullHarness',
        'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1'}))
    entitlements = WORK / 'entitlements.plist'
    entitlements.write_bytes(plistlib.dumps({'com.apple.security.app-sandbox': True,
        'com.apple.security.files.user-selected.read-write': True, 'com.apple.security.files.bookmarks.app-scope': True}))
    run(['codesign', '--force', '--sign', '-', '--entitlements', entitlements, APP])
    run(['codesign', '--verify', '--strict', APP])
    run_id = str(uuid.uuid4())
    directory = WORK/'fixtures'/run_id
    directory.mkdir(parents=True)
    image = WORK/'images'/(run_id+'.sparseimage')
    image.parent.mkdir(exist_ok=True)
    run(['hdiutil', 'create', '-size', '64m', '-fs', 'APFS', '-volname', 'KeepluneSyntheticENOSPC', '-type', 'SPARSE', image], capture_output=True)
    run(['hdiutil', 'attach', image, '-mountpoint', directory, '-nobrowse'], capture_output=True)
    STATE.write_text(json.dumps({'run_id': run_id, 'directory': str(directory), 'image': str(image)}, indent=2)+'\n')
    (directory/'.synthetic-workspace').write_bytes(b'Keeplune sandbox ENOSPC fixture v1\n')
    run(['cargo', 'run', *cargo, '--locked', '-p', 'vault_kdbx', '--features', 'dev-fixtures', '--example',
         'make_resource_fixture', '--', directory/'vault.kdbx', 'binary'])
    saved = json.loads(STATE.read_text())
    saved['source_sha256'] = hashlib.sha256((directory/'vault.kdbx').read_bytes()).hexdigest()
    STATE.write_text(json.dumps(saved, indent=2)+'\n')
    print(json.dumps({'prepared': True, 'synthetic_directory': str(directory), 'image_limit_mib': 64}))


def state():
    saved = json.loads(STATE.read_text())
    root, image = Path(saved['directory']), Path(saved['image'])
    if (str(uuid.UUID(saved['run_id'])) != saved['run_id'] or root.parent != WORK/'fixtures'
            or root.name != saved['run_id'] or root.is_symlink()
            or image.parent != WORK/'images' or image.name != saved['run_id']+'.sparseimage'
            or image.is_symlink() or not os.path.ismount(root)):
        raise SystemExit('Refuse an unknown or unmounted test image')
    if (root/'.synthetic-workspace').read_bytes() != b'Keeplune sandbox ENOSPC fixture v1\n':
        raise SystemExit('Synthetic marker changed')
    return saved


def valid_report(report, run_id):
    return (isinstance(report, dict) and report.get('schema_version') == 1
            and report.get('run_id') == run_id and report.get('passed') is True
            and report.get('synthetic_only') is True
            and report.get('outside_write_denied_before_scope') is True
            and type(report.get('negative_probe_errno')) is int
            and report['negative_probe_errno'] in [errno.EACCES, errno.EPERM]
            and type(report.get('filler_errno')) is int and report['filler_errno'] == errno.ENOSPC
            and type(report.get('native_save_failure_status')) is int and report['native_save_failure_status'] in [13, 14, 15]
            and type(report.get('volume_bytes')) is int and 0 < report['volume_bytes'] <= 96 * 1024 * 1024
            and report.get('observations') == STAGES and report.get('failure_line') is None)


def attachment_owner(model):
    owners = [entry.findtext('String[Key="Title"]/Value') for entry in model.findall('Root/Group/Entry')
              if entry.find('Binary[Key="synthetic.bin"]') is not None]
    if len(owners) != 1 or owners[0] not in ['synthetic-sandbox-enospc', 'Synthetic resource entry']:
        raise SystemExit('Unexpected synthetic attachment ownership')
    return owners[0]


def collect(cli):
    output = WORK/'evidence.json'
    output.write_text(json.dumps({'status': 'incomplete'})+'\n')
    saved = state()
    report = json.loads((WORK/'reports'/(saved['run_id']+'.json')).read_text())
    if not valid_report(report, saved['run_id']):
        raise SystemExit('Incomplete Native disk-full verification; inspect the numeric report')
    root = Path(saved['directory'])
    if any((root / name).exists() for name in ['.keeplune-transaction.new', '.keeplune-enospc-filler']):
        raise SystemExit('Candidate or filler remains after successful recovery')
    database = root/'vault.kdbx'
    final = hashlib.sha256(database.read_bytes()).hexdigest()
    if final == saved['source_sha256']:
        raise SystemExit('Successful retry did not persist an edit')
    result = run([cli, 'export', '-f', 'xml', database], input=b'fixture-only\n', capture_output=True, timeout=60)
    model = ET.fromstring(result.stdout)
    if 'synthetic-sandbox-enospc' not in [entry.findtext('String[Key="Title"]/Value') for entry in model.findall('Root/Group/Entry')]:
        raise SystemExit('Independent persisted value mismatch')
    with tempfile.TemporaryDirectory(prefix='attachment-', dir=WORK) as temporary:
        destination = Path(temporary)/'synthetic.bin'
        run([cli, 'attachment-export', database, attachment_owner(model), 'synthetic.bin', destination],
            input=b'fixture-only\n', capture_output=True, timeout=60)
        if destination.read_bytes() != bytes([7]) * (16 * 1024 * 1024 - 1024):
            raise SystemExit('Independent attachment mismatch')
    if hashlib.sha256(database.read_bytes()).hexdigest() != final:
        raise SystemExit('Independent verification changed ciphertext')
    evidence = {'status': 'passed', 'synthetic_only': True, 'report': report,
        'source_sha256': saved['source_sha256'], 'final_sha256': final,
        'keepassxc_persisted_value_and_attachment_verified': True,
        'candidate_and_filler_absent_after_success': True,
        'limits': ['filler errno is directly observed; Native save returns a stable storage status, not a raw POSIX errno',
                   'single password-only development AES KDF KDBX 4.1 fixture; no full crash/power-loss or F2 release approval']}
    output.write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps({'status': 'passed', 'native_save_failure_status': report['native_save_failure_status'], 'independent_attachment_verified': True}))


def main():
    if sys.platform != 'darwin':
        raise SystemExit('macOS only')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['prepare', 'run', 'collect', 'cleanup'])
    parser.add_argument('--keepassxc', type=Path, default=Path('/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli'))
    args = parser.parse_args()
    if args.phase == 'prepare':
        prepare()
    elif args.phase == 'collect':
        collect(args.keepassxc)
    elif args.phase == 'cleanup':
        saved = state()
        # Normal detach only; retain the image and its synthetic database.
        run(['hdiutil', 'detach', saved['directory']], capture_output=True)
    else:
        saved = state()
        reports = WORK/'reports'; reports.mkdir(exist_ok=True)
        report = reports/(saved['run_id']+'.json')
        if report.exists():
            raise SystemExit('Report already exists; prepare a fresh run')
        run(['open', '-W', '-n', APP, '--stdout', report, '--stderr', reports/(saved['run_id']+'.stderr'),
             '--args', saved['directory'], saved['run_id'], saved['source_sha256']])


if __name__ == '__main__':
    main()
