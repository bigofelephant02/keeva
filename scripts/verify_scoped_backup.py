#!/usr/bin/env python3
"""Internal synthetic borrowed-directory backup ABI check; no user app/data."""
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
from verify_local_product import ROOT, checked


def main():
    target = ROOT / 'target/local-product'
    checked(['cargo', 'build', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')),
             '--locked', '-p', 'vault_native', '--features', 'local-product', '--release', '--target-dir', str(target)])
    checked(['cargo', 'build', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')),
             '--locked', '-p', 'vault_kdbx', '--features', 'dev-fixtures', '--example', 'make_fixture', '--release'])
    # Prove the new exports remain qualified; a current default reader build
    # must not acquire directory backup operations or a storage dependency.
    checked(['cargo', 'build', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')),
             '--locked', '-p', 'vault_native', '--release'])
    expected = ['_kl_backup_scope_due', '_kl_backup_scope_list',
                '_kl_backup_scope_create', '_kl_backup_scope_verify', '_kl_local_restore_backup_scope', '_kl_local_restore_backup_recovery']
    reader = subprocess.run(['nm', '-gU', str(ROOT / 'target/release/libvault_native.a')],
                            capture_output=True, check=True, text=True).stdout
    qualified = subprocess.run(['nm', '-gU', str(target / 'release/libvault_native.a')],
                               capture_output=True, check=True, text=True).stdout
    if any(symbol in reader for symbol in expected) or not all(symbol in qualified for symbol in expected):
        raise RuntimeError('scoped backup export qualification failed')
    binary = target / 'scoped-backup-smoke'
    sources = ['FileAccess.swift', 'WriteDirectoryAccess.swift', 'ReadSourceBinding.swift',
               'LocalWriteBinding.swift', 'RecoveryWorkspace.swift']
    checked(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
             *[str(ROOT / 'native/apple' / source) for source in sources],
             str(ROOT / 'foundation/harness/scoped_backup_smoke.swift'),
             '-I', str(ROOT / 'crates/vault_native/include'),
             str(target / 'release/libvault_native.a'), '-o', str(binary)])
    with tempfile.TemporaryDirectory(prefix='keeplune-scoped-backup-') as temporary:
        work = Path(temporary)
        (work / '.keeplune-interop-fixture').write_text('synthetic-only-v1\n')
        checked([str(ROOT / 'target/release/examples/make_fixture'), str(work / 'input.kdbx')])
        before = (work / 'input.kdbx').read_bytes()
        result = checked([str(binary), str(work)])
        if not result.stdout.startswith(b'PASS:'):
            raise RuntimeError('scoped backup smoke did not report a pass')
        if (work / 'input.kdbx').read_bytes() != before:
            raise RuntimeError('synthetic source changed')
        snapshots = list((work / 'backups').glob('*.kdbx'))
        if len(snapshots) != 1 or snapshots[0].read_bytes() != before:
            raise RuntimeError('scoped backup payload mismatch')
        print(json.dumps({'synthetic_only': True, 'native_swift_scope_contract': 'passed',
                          'fresh_reader_excludes_scope_exports': True, 'qualified_contains_scope_exports': True,
                          'source_unchanged': True, 'ciphertext_sha256': hashlib.sha256(before).hexdigest(),
                          'real_app_sandbox_selection': 'not_tested', 'external_settings_ui': 'not_tested_by_this_harness'}))


if __name__ == '__main__':
    main()
