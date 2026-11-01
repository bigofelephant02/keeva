#!/usr/bin/env python3
"""Run the actual Rust/Swift ABI chain with an injected memory-only OS backend."""
import hashlib
import json
import os
from pathlib import Path
import platform
import shlex
import subprocess
from macos_build_environment import macos_build_environment

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / 'target/native-biometric-joint'
SWIFT = ('native/apple/BiometricKeyStore.swift', 'native/apple/BiometricKeyStoreBridge.swift',
         'foundation/harness/biometric_key_store_fixture_library.swift')
RUST = ('crates/vault_application/src/lib.rs',
        'crates/vault_application/src/quick_unlock.rs',
        'crates/vault_application/src/quick_unlock/configuration.rs',
        'crates/vault_native/src/lib.rs',
        'crates/vault_native/include/keeplune.h', 'crates/vault_native/src/protected_keychain.rs',
        'crates/vault_native/src/protected_keychain/callbacks.rs',
        'crates/vault_native/src/protected_keychain/registration.rs',
        'crates/vault_native/src/protected_keychain/workspace.rs',
        'crates/vault_native/src/protected_keychain/joint_tests.rs',
        'crates/vault_application/src/quick_unlock/authentication.rs')
TEST = 'protected_keychain::joint_tests::swift_memory_provider_real_kdbx_source_enrollment_quick_authentication_and_cancellation'


def verify():
    if platform.system() != 'Darwin':
        raise RuntimeError('The synthetic joint fixture requires macOS')
    if any(path.is_symlink() for path in (WORK, *WORK.parents)):
        raise RuntimeError('Synthetic joint output directory must not contain symlinks')
    WORK.mkdir(parents=True, exist_ok=True)
    receipt = WORK / 'joint-evidence.json'
    binary = WORK / 'fixture.dylib'
    if receipt.is_symlink() or binary.is_symlink():
        raise RuntimeError('Synthetic joint output must not be a symlink')
    receipt.write_text(json.dumps({'status': 'incomplete', 'synthetic_only': True}) + '\n')
    sources = SWIFT + RUST
    before = {p: hashlib.sha256((ROOT / p).read_bytes()).hexdigest() for p in sources}
    architecture = platform.machine()
    if architecture not in ('arm64', 'x86_64'):
        raise RuntimeError('Unsupported synthetic joint architecture')
    built = subprocess.run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
        '-emit-library', '-target', architecture + '-apple-macos12.0',
        *[str(ROOT / p) for p in SWIFT], '-framework', 'Security', '-framework', 'LocalAuthentication',
        '-o', str(binary)], cwd=ROOT, env=macos_build_environment(), capture_output=True, timeout=120)
    (WORK / 'joint-build.log').write_bytes(built.stdout + built.stderr)
    if built.returncode:
        raise RuntimeError('Synthetic Swift library compilation failed; log retained')
    environment = os.environ.copy()
    environment['KEEPLUNE_SYNTHETIC_BIOMETRIC_JOINT'] = '1'
    environment['RUST_TEST_THREADS'] = '1'
    arguments = ['cargo', 'test', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')),
        '-p', 'vault_native', '--features', 'local-product', TEST, '--', '--ignored', '--exact']
    ran = subprocess.run(arguments, cwd=ROOT, env=environment, capture_output=True, timeout=240)
    (WORK / 'joint-run.log').write_bytes(ran.stdout + ran.stderr)
    if ran.returncode or b'1 passed; 0 failed; 0 ignored' not in ran.stdout:
        raise RuntimeError('Rust/Swift joint chain failed; internal diagnostic log retained')
    after = {p: hashlib.sha256((ROOT / p).read_bytes()).hexdigest() for p in sources}
    if before != after:
        raise RuntimeError('Joint fixture sources changed during verification')
    result = {'status': 'passed', 'synthetic_only': True, 'source_hashes': after,
        'swift6_warnings_as_errors': True, 'minimum_macos': '12.0', 'main_abi': 27,
        'dylib_sha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
        'actual_rust_to_swift_callbacks': True, 'actual_kdbx_primary_and_quick_authentication': True,
        'owned_private_workspace_and_configuration': True,
        'platform_cancel_unavailable_and_framing_failure_preserve_configuration': True,
        'provider_only_cancel_during_real_kdf_blocks_publication': True,
        'actual_wrong_factor_disables_configuration_and_primary_fallback_works': True,
        'canceled_operation_does_not_block_exact_owned_cleanup': True,
        'caller_descriptors_closed_before_operations': True,
        'host_destroy_releases_source_registrations': True,
        'library_pinned_until_isolated_test_process_exit': True,
        'real_keychain_operations': False, 'biometric_prompts': False,
        'real_signing_profile_and_hardware_verified': False, 'product_ui_enabled': False}
    receipt.write_text(json.dumps(result, indent=2, sort_keys=True) + '\n')
    return result


if __name__ == '__main__':
    result = verify()
    print(json.dumps({'passed': result['status'] == 'passed', 'actual_rust_swift_kdbx_chain': True,
        'real_keychain_operations': False, 'biometric_prompts': False}))
