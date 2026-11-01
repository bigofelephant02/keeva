#!/usr/bin/env python3
"""Typecheck product adapters, then prove old business wrappers are unavailable."""
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ['FileAccess.swift', 'WriteDirectoryAccess.swift', 'ReadSourceBinding.swift',
           'LocalWriteBinding.swift', 'RecoveryWorkspace.swift']
INSTANCE = ['edit', 'mutate', 'createEntry', 'editEntry', 'changeCredentials',
            'addAttachment', 'restoreBackup', 'save', 'state']
STATIC = ['unlockSource', 'restore', 'bindLegacy']
GRANTS = ['legacyVaultAccess', 'legacyVault', 'legacyRecoveryAccess', 'legacyRecovery']


def main():
    with tempfile.TemporaryDirectory(prefix='keeplune-swift-isolation-') as temporary:
        probe = Path(temporary) / 'probe.swift'
        args = ['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library', '-typecheck',
                *[str(ROOT / 'native/apple' / source) for source in SOURCES],
                str(probe), '-I', str(ROOT / 'crates/vault_native/include')]
        probe.write_text('import Foundation\nfunc accepted(_ value: NativeLocalWriteBinding) { _ = value.transportIdentity }\n')
        baseline = subprocess.run(args, capture_output=True, text=True)
        if baseline.returncode:
            raise RuntimeError('Product adapter baseline failed to typecheck: ' + baseline.stderr[-3000:])
        lines = ['import Foundation', 'func rejected(_ value: NativeLocalWriteBinding, _ source: NativeReadSourceBinding) {']
        lines += [f'    _ = value.{name}' for name in INSTANCE + GRANTS]
        lines += [f'    _ = NativeLocalWriteBinding.{name}' for name in STATIC]
        lines += ['    _ = source.unlock', '}', 'func rejectedType(_: NativeNewAttachment) {}']
        probe.write_text('\n'.join(lines) + '\n')
        rejected = subprocess.run(args, capture_output=True, text=True)
        expected = [f"has no member '{name}'" for name in INSTANCE + GRANTS + STATIC + ['unlock']]
        expected += ["cannot find type 'NativeNewAttachment'"]
        if rejected.returncode == 0 or any(message not in rejected.stderr for message in expected):
            raise RuntimeError('Product build unexpectedly exposes a legacy method/type or a probe failed for another reason')
    print(json.dumps({'product_adapters_typecheck': 'passed',
                      'legacy_business_member_names_unavailable': len(INSTANCE + STATIC) + 1,
                      'harness_only_grant_accessors_unavailable': len(GRANTS),
                      'legacy_attachment_descriptor_unavailable': True,
                      'runtime_hidden_switch_added': False}))


if __name__ == '__main__':
    main()
