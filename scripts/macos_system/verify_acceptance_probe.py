#!/usr/bin/env python3
"""Check that internal stage-probe and legacy write ABIs stay out of the product."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import json
import os
from pathlib import Path
import platform
import shlex
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SYMBOLS = {'kl_acceptance_probe_abi_version', 'kl_acceptance_probe_arm', 'kl_acceptance_probe_disarm'}
LEGACY_WRITE_SYMBOLS = {
    'kl_local_mutate', 'kl_local_save', 'kl_local_change_credentials',
    'kl_local_edit', 'kl_local_edit_in_group', 'kl_local_edit_with_tags',
    'kl_local_edit_with_removals', 'kl_local_edit_with_attachments',
    'kl_local_create_with_attachments', 'kl_local_attachment_add', 'kl_attachment_export',
    'kl_local_source_unlock', 'kl_local_bind', 'kl_local_restore', 'kl_local_reconcile',
    'kl_local_reauthorize', 'kl_local_recovery_probe', 'kl_local_recovery_inspect',
    'kl_local_recovery_retire_saved', 'kl_local_file_recover', 'kl_local_draft_recover',
    'kl_local_new_begin', 'kl_local_new_create', 'kl_local_new_cancel', 'kl_local_new_close',
}


def run(args, **kwargs):
    return subprocess.run([str(value) for value in args], cwd=ROOT, check=True, **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--skip-tests', action='store_true')
    args = parser.parse_args()
    evidence_path = ROOT/'target/acceptance-stage-probe/evidence.json'
    evidence_path.parent.mkdir(parents=True, exist_ok=True)
    evidence_path.write_text(json.dumps({'status': 'incomplete'})+'\n')
    extra = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    if not args.skip_tests:
        run(['cargo', 'test', *extra, '--locked', '-p', 'vault_native', '--features', 'acceptance-storage-probe', '--lib', 'acceptance_probe'])
    graph = run(['cargo', 'tree', *extra, '--locked', '-p', 'vault_native', '--features', 'local-product',
                 '--edges', 'normal,build,features'], capture_output=True, text=True).stdout
    if any(f'feature "{name}"' in graph for name in (
        'acceptance-probe', 'acceptance-storage-probe', 'legacy-write-harness',
    )):
        raise SystemExit('Acceptance capability entered a product feature graph')
    if platform.system() != 'Darwin':
        raise SystemExit('Artifact/Swift checks require macOS; Rust tests completed')
    archives = []
    for target, features in [('target/acceptance-product', 'local-product'),
                             ('target/acceptance-stage-probe', 'legacy-write-harness,acceptance-storage-probe')]:
        run(['cargo', 'build', *extra, '--locked', '-p', 'vault_native', '--features', features, '--release', '--target-dir', target])
        archives.append(ROOT/target/'release/libvault_native.a')
    found = []
    for archive in archives:
        result = run(['nm', '-gU', archive], capture_output=True, text=True)
        found.append({line.split()[-1].lstrip('_') for line in result.stdout.splitlines() if line.split()})
    internal_symbols = SYMBOLS | LEGACY_WRITE_SYMBOLS
    if found[0] & internal_symbols or not internal_symbols.issubset(found[1]):
        raise SystemExit('Acceptance ABI artifact exclusion/presence check failed')
    binary = ROOT/'target/acceptance-stage-probe/swift-abi-smoke'
    run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
         ROOT/'foundation/harness/acceptance_probe_smoke.swift', '-I', ROOT/'crates/vault_native/include',
         '-I', ROOT/'foundation/acceptance_probe/include', archives[1], '-o', binary])
    run([binary])
    evidence = {'status': 'passed', 'abi': 1, 'product_feature_graphs_exclude_observer': True,
                'product_archive_excludes_acceptance_symbols': True, 'acceptance_archive_contains_symbols': True,
                'product_archive_excludes_legacy_write_symbols': True, 'acceptance_archive_contains_legacy_write_symbols': True,
                'swift_abi_lifecycle_smoke': True,
                'limits': ['infrastructure only; does not prove the Sandbox mid-save SIGKILL matrix']}
    evidence_path.write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps(evidence))


if __name__ == '__main__':
    main()
