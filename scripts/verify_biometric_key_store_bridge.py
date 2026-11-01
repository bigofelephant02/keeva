#!/usr/bin/env python3
"""Compile/run only the injected synthetic biometric provider harness.

Does not build the app, invoke Cargo, sign anything, inspect Keychain items or
perform biometric authentication. All SecItem calls are memory-only test doubles.
"""
import hashlib
import json
from pathlib import Path
import platform
import subprocess

from macos_build_environment import macos_build_environment

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / 'target/native-biometric-key-store-bridge'
SOURCES = ('native/apple/BiometricKeyStore.swift', 'native/apple/BiometricKeyStoreBridge.swift', 'foundation/harness/biometric_key_store_bridge_smoke.swift')
EXPECTED = b'PASS: borrowed raw biometric bridge, retained ownership, exact OSStatus and in-flight cancellation; memory-only Security calls\n'


def verify():
    if platform.system() != 'Darwin':
        raise RuntimeError('The synthetic Security-framework harness requires macOS')
    if WORK.is_symlink() or any(parent.is_symlink() for parent in WORK.parents):
        raise RuntimeError('Synthetic output directory must not contain symlinks')
    WORK.mkdir(parents=True, exist_ok=True)
    receipt = WORK / 'evidence.json'
    if receipt.is_symlink():
        raise RuntimeError('Synthetic receipt must not be a symlink')
    receipt.write_text(json.dumps({'status': 'incomplete', 'synthetic_only': True}) + '\n')
    architecture = platform.machine()
    if architecture not in ('arm64', 'x86_64'):
        raise RuntimeError('Unsupported synthetic harness architecture')
    before = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in SOURCES}
    binary = WORK / 'biometric-key-store-bridge-smoke'
    if binary.is_symlink():
        raise RuntimeError('Synthetic executable must not be a symlink')
    arguments = ['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
                 '-target', architecture + '-apple-macos12.0',
                 *[str(ROOT / name) for name in SOURCES],
                 '-framework', 'Security', '-framework', 'LocalAuthentication', '-o', str(binary)]
    built = subprocess.run(arguments, cwd=ROOT, env=macos_build_environment(), capture_output=True, timeout=120)
    (WORK / 'build.log').write_bytes(built.stdout + built.stderr)
    if built.returncode:
        raise RuntimeError('Synthetic biometric provider compilation failed; internal diagnostic log retained')
    ran = subprocess.run([str(binary)], cwd=ROOT, capture_output=True, timeout=30)
    (WORK / 'run.log').write_bytes(ran.stdout + ran.stderr)
    if ran.returncode or ran.stdout != EXPECTED:
        raise RuntimeError('Injected biometric provider harness failed; no acceptance receipt issued')
    after = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in SOURCES}
    if before != after:
        raise RuntimeError('Provider sources changed during verification')
    result = {'status': 'passed', 'synthetic_only': True, 'source_hashes': after,
              'minimum_macos': '12.0', 'swift6_warnings_as_errors': True,
              'security_item_operations': 'injected memory-only backend',
              'real_keychain_item_reads_writes_deletes': False, 'biometric_prompts': False,
              'access_control_object_creation_only': True,
              'data_protection_keychain_queries': True, 'synchronizable': False,
              'this_device_only': True, 'current_biometric_set_only': True,
              'duplicate_never_overwrites': True, 'exact_record_delete': True,
              'ownership_tag_attribute_and_conditional_delete': 'injected matching only',
              'ownership_delete_reads_material': False,
              'read_is_interactive': True,
              'operation_cancel_invalidates_active_context': True,
              'blocked_query_cancelled_from_another_thread': True,
              'pre_cancel_never_starts_query': True,
              'real_keychain_ownership_matching_verified': False,
              'store_success_is_enrollment_success': False,
              'material_borrow_and_error_cleanup': True,
              'cancellation_unavailability_and_osstatus_preserved': True,
              'product_ui_channel_abi_wired': False,
              'raw_native_bridge_exports_compiled': True,
              'canceled_query_drops_late_material': True,
              'canceled_operation_cleanup_independent': True,
              'limits': ['Real signed-app Keychain/biometric behavior is not exercised',
                         'Security owns returned immutable CFData; its physical zeroization is not proven',
                         'Swift closure pointer-borrow lifetime is a caller contract, not a Rust lifetime proof']}
    receipt.write_text(json.dumps(result, indent=2, sort_keys=True) + '\n')
    return result


def main():
    result = verify()
    print(json.dumps({'passed': result['status'] == 'passed', 'synthetic_only': True,
                      'real_keychain_item_reads_writes_deletes': False, 'biometric_prompts': False}))


if __name__ == '__main__':
    main()
