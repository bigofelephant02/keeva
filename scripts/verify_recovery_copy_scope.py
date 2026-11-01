#!/usr/bin/env python3
"""Verify the private recovery copy scope platform adapter; never invokes Cargo.

Pass four marked official synthetic fixture input files in password/combo/keyfile/
empty-combo order. Only registration and lease lifecycle run, never recovery authentication or copying.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ['native/apple/FileAccess.swift', 'native/apple/WriteDirectoryAccess.swift',
           'native/apple/ReadSourceBinding.swift', 'native/apple/LocalWriteBinding.swift',
           'native/apple/RecoveryWorkspace.swift', 'native/apple/RecoveryCopyScopeBinding.swift',
           'native/apple/OutputScopeBinding.swift', 'native/apple/RecoveryMutationScopeBinding.swift',
           'foundation/harness/recovery_copy_scope_smoke.swift']


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def synthetic_fixture(path):
    if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= 32 * 1024 * 1024:
        raise RuntimeError('Bounded regular synthetic fixture required')
    resolved = path.resolve()
    if not resolved.is_relative_to(ROOT / 'target'):
        raise RuntimeError('Fixture must be inside the internal target workspace')
    marker = path.parent / '.keeplune-interop-fixture'
    if marker.is_symlink() or not marker.is_file() or marker.read_bytes() != b'synthetic-only-v1\n':
        raise RuntimeError('Synthetic fixture marker missing')
    return resolved


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path, default=ROOT / 'target/local-product/release/libvault_native.a')
    parser.add_argument('fixtures', type=Path, nargs=4)
    args = parser.parse_args()
    if args.archive.is_symlink() or not args.archive.is_file():
        raise RuntimeError('Existing regular Native archive required; build it separately')
    archive = args.archive.resolve()
    fixtures = [synthetic_fixture(path) for path in args.fixtures]
    before = [digest(path) for path in fixtures]
    work = ROOT / 'target/local-product'
    work.mkdir(parents=True, exist_ok=True)
    binary = work / 'recovery-copy-scope-smoke'
    result = subprocess.run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
                             *[str(ROOT / source) for source in SOURCES], '-I', str(ROOT / 'crates/vault_native/include'),
                             str(archive), '-o', str(binary)], cwd=ROOT, capture_output=True, timeout=120)
    (work / 'recovery-copy-scope-build.log').write_bytes(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Recovery copy scope compilation failed; log retained')
    result = subprocess.run([str(binary), *map(str, fixtures)], cwd=ROOT, capture_output=True, timeout=120)
    (work / 'recovery-copy-scope-run.log').write_bytes(result.stdout + result.stderr)
    expected = b'PASS: recovery copy owned private scopes, four locked sources, detached host, exact close\n'
    if result.returncode or result.stdout != expected:
        raise RuntimeError('Recovery copy scope verification failed; log retained')
    if before != [digest(path) for path in fixtures]:
        raise RuntimeError('Synthetic source changed')
    print(json.dumps({'synthetic_only': True, 'main_abi': 27, 'recovery_copy_scope_abi': 1,
                      'archive_sha256': digest(archive), 'source_sha256': {source: digest(ROOT / source) for source in SOURCES},
                      'owned_callbacks_same_thread_borrowed_lease_and_revoke': 'passed',
                      'four_locked_source_registrations': 'passed', 'detached_empty_host_registration': 'passed', 'invalid_shape_wrong_owner': 'refused',
                      'registration_retain_release_exact_close': 'passed',
                      'request_bound_output_and_completion_invalid_request': 'refused',
                      'valid_recovery_destination_plan_or_finish_tested': False, 'fixture_hashes_unchanged': True,
                      'typed_finish_or_recovery_archival_invoked': False, 'actual_app_sandbox_or_gui': False}))


if __name__ == '__main__':
    main()
