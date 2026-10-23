#!/usr/bin/env python3
"""Internal synthetic 4.0 -> 4.1 copy codec qualification; no product write path.

Official unchanged KeePass creates authenticated 4.0 inputs; compare complete
modeled data, protection, ordered history and attachment bytes after conversion.
No decrypted data, field values or credentials leave captured subprocesses.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

from verify_keepassxc import ROOT, checked
from verify_keepass_preservation import SDK, DLL, XC, authentication, core_check, xc_export, xc_attachments
from verify_preservation import normalize, check_algorithm_header


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--authorized-destination', action='store_true', help='use formal create-only destination and combined Core/platform publication fence')
    parser.add_argument('--faults', action='store_true', help='also check 48 actual storage SIGKILL points using an actual 4.0 source and converted candidate')
    parser.add_argument('--native', action='store_true', help='use formal copy Native ABI and production Swift binding')
    args = parser.parse_args()
    if args.native: args.authorized_destination = True
    if args.faults and not args.authorized_destination:
        parser.error('--faults requires --authorized-destination')
    engine = json.loads(checked(['python3', 'scripts/verify_keepass_engine.py'], stage='unchanged independent engine').stdout)
    subprocess.run(['cargo', 'build', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')), '--locked', '-p', 'vault_kdbx', '--features', 'dev-fixtures,copy-upgrade', '--examples', '--release'], cwd=ROOT, check=True)
    if args.authorized_destination:
        subprocess.run(['cargo', 'build', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')), '--locked', '-p', 'vault_storage', '--features', 'dev-fixtures,copy-upgrade', '--examples', '--release'], cwd=ROOT, check=True)
    native = json.loads(checked(['python3', 'scripts/verify_copy_product.py', '--prepare-only'], stage='formal copy Native/Swift build').stdout) if args.native else None
    fault_points = 0
    cases = []
    with tempfile.TemporaryDirectory(prefix='keeplune-copy-upgrade-') as directory:
        for kdf in ['aes', 'argon2d', 'argon2id']:
            for cipher in ['aes', 'chacha']:
                profile = kdf + '-' + cipher
                for mode in ['password', 'combo', 'keyfile', 'empty-combo']:
                    work = Path(directory) / (profile + '-' + mode)
                    work.mkdir()
                    (work / '.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK), str(DLL), 'create-four-zero', str(work), profile, mode], stage='independent authenticated 4.0 source')
                    original = (work / 'input.kdbx').read_bytes()
                    if original[8:12] != b'\x00\x00\x04\x00':
                        raise RuntimeError('Independent source is not KDBX 4.0')
                    secret, auth, _ = authentication(mode, work)
                    before = xc_export(XC, work / 'input.kdbx', auth, secret)
                    before_pool = xc_attachments(work / 'input.kdbx', before, auth, secret, work)
                    checked([native['binary'] if args.native else str(ROOT / ('target/release/examples/create_upgrade_synthetic' if args.authorized_destination else 'target/release/examples/upgrade_synthetic_fixture')), str(work), mode], stage='Core explicit copy preparation and lifecycle')
                    output = work / 'rust.kdbx'
                    content = output.read_bytes()
                    if content[8:12] != b'\x01\x00\x04\x00':
                        raise RuntimeError('Upgrade candidate is not KDBX 4.1')
                    check_algorithm_header(content, profile)
                    if args.faults and profile == 'aes-aes' and mode == 'password':
                        checked([str(ROOT / 'target/release/examples/storage_fault_harness'), str(work / 'input.kdbx'), str(output)], stage='actual upgraded candidate storage SIGKILL recovery')
                        fault_points = 48
                    checked([str(SDK), str(DLL), 'compare', str(work), profile, mode], stage='independent full upgrade fidelity')
                    checked([str(SDK), str(DLL), 'resave', str(work), profile, mode], stage='independent resave')
                    checked([str(SDK), str(DLL), 'compare-resaved', str(work), profile, mode], stage='independent resave fidelity')
                    for candidate in [output, work / 'independent.kdbx']:
                        core_check(candidate, mode, work)
                    after = xc_export(XC, output, auth, secret)
                    after_pool = xc_attachments(output, after, auth, secret, work)
                    if normalize(before, before_pool) != normalize(after, after_pool):
                        raise RuntimeError('Independent XC copy semantics differ')
                    if (work / 'input.kdbx').read_bytes() != original:
                        raise RuntimeError('Source bytes changed')
                    cases.append({'profile': profile, 'credentials': mode, 'source_sha256': hashlib.sha256(original).hexdigest(), 'copy_sha256': hashlib.sha256(content).hexdigest(), 'authenticated_4_0_source': True, 'qualified_4_1_reopen': True, 'keepass_exact_semantics_and_resave': 'passed', 'keepassxc_semantics_and_attachments': 'passed', 'source_unchanged': True, 'lock_revokes_candidate': True})
    print(json.dumps({'synthetic_only': True, 'scope': 'Formal Native copy ABI1 and production Swift capabilities; no actual sandbox or GUI' if args.native else 'Formal create-only destination with combined Core/platform publication fence; no Native or GUI integration' if args.authorized_destination else 'Explicit copy-only Core/codec preparation, not Native or product save-as', 'full_product_complete': False, 'formal_native': native, 'engine': engine, 'cases': cases, 'case_count': len(cases), 'storage_sigkill_points': fault_points, 'storage_sigkill_scope': 'storage path/FD/authorized create/replace using 4.0 original and actual 4.1 candidate; not Native or persistent Core copy ledger', 'limits': ['Platform scope backend is injected in headless validation; actual sandbox and GUI pending', 'No GUI copy upgrade acceptance', 'No Native or persistent Core copy-ledger interruption acceptance', '4.1-only features cannot exist in authenticated 4.0 input; source comparator uses the actual 4.0 file']}))

if __name__ == '__main__':
    main()
