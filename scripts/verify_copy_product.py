#!/usr/bin/env python3
"""Strict formal copy Native/Swift qualification on independent synthetic 4.0 inputs."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS
import argparse
import hashlib
import json
import os
import subprocess
import re
import shlex
import tempfile
from pathlib import Path
from verify_local_product import ROOT, checked
from verify_keepass_preservation import SDK, DLL


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prepare-only', action='store_true')
    args = parser.parse_args()
    target = ROOT / 'target/copy-product'
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    checked(['cargo', 'build', *cargo, '--locked', '-p', 'vault_native', '--features', 'copy-product', '--release', '--target-dir', str(target)])
    archive = target / 'release/libvault_native.a'
    symbols = checked(['nm', '-gU', str(archive)]).stdout
    if any(marker in symbols for marker in [b'_kltf_', b'SyntheticEditCodec', b'FixtureWorkspace', b'FdFixtureState']):
        raise RuntimeError('Development code entered copy Native archive')
    sources = ['native/apple/FileAccess.swift', 'native/apple/WriteDirectoryAccess.swift', 'native/apple/ReadSourceBinding.swift', 'native/apple/LocalWriteBinding.swift', 'native/apple/RecoveryWorkspace.swift', 'native/apple/UpgradeCopyBinding.swift', 'foundation/harness/copy_product_smoke.swift']
    binary = target / 'copy-smoke'
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS, '-swift-version', '6', '-warnings-as-errors', '-parse-as-library', *sources, '-I', 'crates/vault_native/include', str(archive), '-o', str(binary)])
    if args.prepare_only:
        print(json.dumps({'binary': str(binary), 'archive_sha256': hashlib.sha256(archive.read_bytes()).hexdigest()}))
        return
    checked(['python3', 'scripts/verify_keepass_engine.py'])
    modes = ['password', 'combo', 'keyfile', 'empty-combo']
    with tempfile.TemporaryDirectory(prefix='keeplune-copy-native-') as directory:
        for mode in modes:
            work = Path(directory) / mode
            work.mkdir()
            (work / '.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
            checked([str(SDK), str(DLL), 'create-four-zero', str(work), 'aes-aes', mode])
            original = (work / 'input.kdbx').read_bytes()
            result = subprocess.run([str(binary), str(work), mode], cwd=ROOT, capture_output=True, timeout=60)
            if result.returncode:
                safe = re.fullmatch(rb'(COPY_INVARIANT_[0-9]+|COPY_CORE_[0-9]+|COPY_PLATFORM_FAILURE)\n', result.stderr)
                raise RuntimeError(safe.group(1).decode() if safe else 'Copy verification failed without safe diagnostic')
            if not result.stdout.startswith(b'PASS: formal copy ABI1,'):
                raise RuntimeError('Unexpected formal copy result')
            checked([str(SDK), str(DLL), 'compare', str(work), 'aes-aes', mode])
            if (work / 'input.kdbx').read_bytes() != original:
                raise RuntimeError('Synthetic original changed')
    print(json.dumps({'synthetic_only': True, 'copy_abi': 1, 'main_abi': 6, 'local_abi': 1, 'four_credentials_production_native_swift_copy': 'passed', 'continued_formal_4_1_edit_recovery_save': 'passed', 'native_directory_scope_refusal_regrant': 'passed', 'lock_revocation': 'passed', 'source_unchanged': True, 'archive_sha256': hashlib.sha256(archive.read_bytes()).hexdigest(), 'actual_app_sandbox_or_gui': False}))


if __name__ == '__main__':
    main()
