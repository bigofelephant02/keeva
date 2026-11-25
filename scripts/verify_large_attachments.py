#!/usr/bin/env python3
"""Synthetic 17 MiB Native edit/export/recovery with two independent engines."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import hashlib
import json
import os
from pathlib import Path
import random
import shlex
import subprocess
import tempfile
from verify_local_product import ROOT, checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
from verify_keepass_preservation import SDK, DLL, XC, authentication
from verify_attachments import probe
from macos_build_environment import macos_build_environment


def main():
    checked(['python3', 'scripts/interop/verify_keepass_engine.py'])
    target = ROOT / LEGACY_WRITE_TARGET
    subprocess.run(['cargo', 'build', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')),
                    '--locked', '-p', 'vault_native', '--features', LEGACY_WRITE_FEATURE, '--release',
                    '--target-dir', str(target)], cwd=ROOT, env=macos_build_environment(), check=True)
    binary = target / 'large-attachments-smoke'
    sources = ['FileAccess.swift', 'WriteDirectoryAccess.swift', 'ReadSourceBinding.swift', 'LocalWriteBinding.swift', 'RecoveryWorkspace.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS, '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
             *[str(ROOT / 'native/apple' / source) for source in sources],
             str(ROOT / 'foundation/harness/attachments_smoke.swift'), '-I', str(ROOT / 'crates/vault_native/include'),
             str(target / 'release/libvault_native.a'), '-o', str(binary)])
    data = random.Random(0xA04).randbytes(17 * 1024 * 1024)
    digest = hashlib.sha256(data).hexdigest()
    cases = []
    with tempfile.TemporaryDirectory(prefix='keeplune-large-attachments-') as temporary:
        for mode in ['password', 'combo', 'keyfile', 'empty-combo']:
            work = Path(temporary) / mode
            work.mkdir()
            (work / '.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
            (work / 'large-input.bin').write_bytes(data)
            probe([str(SDK), str(DLL), 'create-fields', str(work), 'aes-aes', mode])
            original = (work / 'input.kdbx').read_bytes()
            probe([str(binary), str(work), mode, 'large'])
            probe([str(SDK), str(DLL), 'compare-large-attachment', str(work), 'aes-aes', mode])
            probe([str(SDK), str(DLL), 'resave-large-attachment', str(work), 'aes-aes', mode])
            probe([str(SDK), str(DLL), 'compare-large-attachment', str(work), 'aes-aes', mode, 'resaved'])
            secret, auth, _ = authentication(mode, work)
            for database in ['rust.kdbx', 'independent-rust.kdbx']:
                destination = work / (database + '.bin')
                result = subprocess.run([str(XC), 'attachment-export', *auth, str(work / database),
                                         '/Nested 合成/SYNTHETIC_LARGE_ATTACHMENT', 'large.bin', str(destination)],
                                        input=secret, capture_output=True, timeout=120)
                if result.returncode or not destination.is_file() or hashlib.sha256(destination.read_bytes()).hexdigest() != digest:
                    raise RuntimeError('Independent large attachment bytes differ')
            if (work / 'input.kdbx').read_bytes() != original:
                raise RuntimeError('Synthetic source changed')
            cases.append({'credentials': mode, 'bytes': len(data), 'sha256': digest,
                          'budget_refusal_source_unchanged': True, 'encrypted_recovery': True,
                          'keepass_full_semantics_history_binaries_resave': True, 'keepassxc_export_exact': True})
    print(json.dumps({'synthetic_only': True, 'profile': 'aes-aes', 'cases': cases,
                      'limits': ['current whole-document resource envelopes still apply', 'GUI and App Sandbox separate']}))


if __name__ == '__main__':
    main()
