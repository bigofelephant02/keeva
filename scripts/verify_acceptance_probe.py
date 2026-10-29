#!/usr/bin/env python3
"""Internal stage-probe ABI and exclusion from product artifacts. No .app output."""
import argparse
import json
import os
from pathlib import Path
import platform
import shlex
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SYMBOLS = {'kl_acceptance_probe_abi_version', 'kl_acceptance_probe_arm', 'kl_acceptance_probe_disarm'}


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
    for feature in ['local-product', 'copy-product']:
        graph = run(['cargo', 'tree', *extra, '--locked', '-p', 'vault_native', '--features', feature,
                     '--edges', 'normal,build,features'], capture_output=True, text=True).stdout
        if 'feature "acceptance-probe"' in graph or 'feature "acceptance-storage-probe"' in graph:
            raise SystemExit('Acceptance observer entered a product feature graph')
    if platform.system() != 'Darwin':
        raise SystemExit('Artifact/Swift checks require macOS; Rust tests completed')
    archives = []
    for target, features in [('target/acceptance-product', 'copy-product'),
                             ('target/acceptance-stage-probe', 'copy-product,acceptance-storage-probe')]:
        run(['cargo', 'build', *extra, '--locked', '-p', 'vault_native', '--features', features, '--release', '--target-dir', target])
        archives.append(ROOT/target/'release/libvault_native.a')
    found = []
    for archive in archives:
        result = run(['nm', '-gU', archive], capture_output=True, text=True)
        found.append({line.split()[-1].lstrip('_') for line in result.stdout.splitlines() if line.split()})
    if found[0] & SYMBOLS or not SYMBOLS.issubset(found[1]):
        raise SystemExit('Acceptance ABI artifact exclusion/presence check failed')
    binary = ROOT/'target/acceptance-stage-probe/swift-abi-smoke'
    run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
         ROOT/'foundation/harness/acceptance_probe_smoke.swift', '-I', ROOT/'crates/vault_native/include',
         '-I', ROOT/'foundation/acceptance_probe/include', archives[1], '-o', binary])
    run([binary])
    evidence = {'status': 'passed', 'abi': 1, 'product_feature_graphs_exclude_observer': True,
                'product_archive_excludes_acceptance_symbols': True, 'acceptance_archive_contains_symbols': True,
                'swift_abi_lifecycle_smoke': True,
                'limits': ['infrastructure only; does not prove the Sandbox mid-save SIGKILL matrix']}
    evidence_path.write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps(evidence))


if __name__ == '__main__':
    main()
