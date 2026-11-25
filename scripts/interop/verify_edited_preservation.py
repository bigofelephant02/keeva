#!/usr/bin/env python3
"""Internal synthetic Core edit/FD save -> independent KeePass/KeePassXC checks.
Never reads user vaults or emits decrypted fields, models, XML or credentials.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
from legacy_swift_sources import LEGACY_WRITE_TARGET
import base64
import copy
import hashlib
import json
import os
import re
from pathlib import Path
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepassxc import ROOT, checked
from verify_keepass_preservation import SDK, DLL, XC, authentication, core_check, xc_export, xc_attachments
from verify_preservation import check_algorithm_header, normalize


def expected_edit(before_xml, after_xml, full_fields=False):
    expected = ET.fromstring(before_xml)
    recycle_id = (expected.findtext('Meta/RecycleBinUUID')
                  if expected.findtext('Meta/RecycleBinEnabled', '').lower() == 'true' else None)

    def active_entries(group):
        if recycle_id and group.findtext('UUID') == recycle_id:
            return
        yield from group.findall('Entry')
        for child in group.findall('Group'):
            yield from active_entries(child)

    entries = active_entries(expected.find('Root/Group'))
    target = min(entries, key=lambda entry: base64.b64decode(entry.findtext('UUID')))
    actual = next(entry for entry in ET.fromstring(after_xml).findall('.//Group/Entry') if entry.findtext('UUID') == target.findtext('UUID'))
    snapshot = copy.deepcopy(target)
    history = snapshot.find('History')
    if history is not None:
        snapshot.remove(history)
    history = target.find('History')
    if history is None:
        history = ET.SubElement(target, 'History')
    history.append(snapshot)
    title = next(field.find('Value') for field in target.findall('String') if field.findtext('Key') == 'Title')
    title.text = 'SYNTHETIC_EDITED_TITLE'
    if full_fields:
        protected = target.find("String[Key='Password']/Value").attrib.copy()
        for name, text in [('UserName','SYNTHETIC_EDITED_USERNAME'), ('Password','SYNTHETIC_EDITED_PASSWORD'), ('URL','https://synthetic.invalid/edited'), ('Notes','合成修改\n第二行'), ('Synthetic edit custom','SYNTHETIC_EDITED_CUSTOM')]:
            item = next((field for field in target.findall('String') if field.findtext('Key') == name), None)
            if item is None:
                item = ET.SubElement(target, 'String')
                ET.SubElement(item, 'Key').text = name
                value = ET.SubElement(item, 'Value')
                policy = {'UserName':'ProtectUserName', 'URL':'ProtectURL', 'Notes':'ProtectNotes'}.get(name)
                if name == 'Synthetic edit custom' or (policy and expected.findtext('Meta/MemoryProtection/' + policy) == 'True'): value.attrib.update(protected)
            else: value = item.find('Value')
            value.text = text

    target.find('Times/LastModificationTime').text = actual.findtext('Times/LastModificationTime')
    return ET.tostring(expected)


def compare_engine(command, stage):
    result = subprocess.run(command, capture_output=True, cwd=ROOT, timeout=60)
    if result.returncode:
        # Only the owned comparator's XML element names are permitted out. Never
        # forward external errors, field keys/values or a decrypted projection.
        match = re.search(rb'^Independent edited comparison failed: ([A-Za-z/]{1,512})$', result.stderr, re.MULTILINE)
        category = match.group(1).decode('ascii') if match else 'no-safe-structural-category'
        raise RuntimeError(f"Independent synthetic comparison failed: {stage}; element={category}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--session-key', action='store_true', help='exercise formal session-key codec, still synthetic inputs only')
    parser.add_argument('--staged-fields', action='store_true', help='stage six fields and validated ciphertext atomically')
    parser.add_argument('--authorized-directory', action='store_true', help='formal single-file directory adapter with mandatory Core fence')
    parser.add_argument('--recoverable', action='store_true', help='persist draft, lock, fresh-credential recovery and exact candidate save')
    parser.add_argument('--local-product', action='store_true', help='formal Native ABI and production Swift write binding')
    parser.add_argument('--kdbx-4.0', dest='four_zero', action='store_true',
                        help='use independent KDBX 4.0 fixtures and verify the saved minor version')
    args = parser.parse_args()
    if args.local_product: args.recoverable = True
    if args.recoverable: args.authorized_directory = True
    if args.authorized_directory: args.staged_fields = True
    if args.staged_fields: args.session_key = True
    version = b'\x00\x00\x04\x00' if args.four_zero else b'\x01\x00\x04\x00'
    fixture_command = ('create-four-zero' if args.four_zero
                       else 'create-fields' if args.staged_fields else 'create')
    engine = json.loads(checked(['python3', 'scripts/interop/verify_keepass_engine.py'], stage='verify independent source/engine').stdout)
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    features = 'vault_storage/dev-fixtures,vault_kdbx/dev-fixtures' + (',vault_storage/local-write' if args.session_key else '')
    if args.authorized_directory: features += ',vault_storage/authorized-storage'
    if args.recoverable: features += ',vault_storage/recovery-store'
    subprocess.run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_storage', '-p', 'vault_kdbx', '--features', features, '--examples', '--release'], cwd=ROOT, check=True)
    native = json.loads(checked(['python3','scripts/verify_local_product.py'], stage='formal Native/Swift qualification').stdout) if args.local_product else None
    cases = []
    fault_points = 0
    envelope_fault_points = 0
    with tempfile.TemporaryDirectory(prefix='keeplune-edited-matrix-') as temporary:
        for kdf in ['aes', 'argon2d', 'argon2id']:
            for cipher in ['aes', 'chacha']:
                profile = kdf + '-' + cipher
                for mode in ['password', 'combo', 'keyfile', 'empty-combo']:
                    work = Path(temporary) / (profile + '-' + mode)
                    work.mkdir()
                    (work / '.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK), str(DLL), fixture_command, str(work), profile, mode], stage='independent rich source')
                    original = (work / 'input.kdbx').read_bytes()
                    if original[8:12] != version:
                        raise RuntimeError('Independent fixture has an unexpected KDBX version')
                    secret, auth, _ = authentication(mode, work)
                    before_xml = xc_export(XC, work / 'input.kdbx', auth, secret)
                    before_pool = xc_attachments(work / 'input.kdbx', before_xml, auth, secret, work)
                    if args.local_product:
                        checked([str(ROOT/LEGACY_WRITE_TARGET/'local-smoke'),'interop',str(work),mode], stage=f'formal Native/Swift edit/disk recovery/save {profile}/{mode}')
                    else:
                        checked([str(ROOT / 'target/release/examples/edit_synthetic_fixture'), str(work), mode, *(['--recoverable'] if args.recoverable else ['--authorized-directory'] if args.authorized_directory else ['--staged-fields'] if args.staged_fields else ['--session-key'] if args.session_key else [])], stage='Core synthetic edit/FD save/backup')
                    output = work / 'rust-edited.kdbx'
                    content = output.read_bytes()
                    if content[8:12] != version:
                        raise RuntimeError('Edited candidate did not preserve the KDBX version')
                    check_algorithm_header(content, profile)
                    if profile == 'aes-aes' and mode == 'password':
                        checked([str(ROOT / 'target/release/examples/storage_fault_harness'), str(work / 'input.kdbx'), str(output)], stage='edited candidate 32 actual SIGKILL/recovery points')
                        fault_points = 48 if args.authorized_directory else 32
                        if args.recoverable:
                            # A separately marked wire fixture for recovery-envelope
                            # transactions: known original KDBX payload and the actual
                            # Core-produced edited envelope. Never outputs plaintext.
                            envelope = (work / 'synthetic-recovery.klr').read_bytes()
                            prior = bytearray(envelope[:152])
                            prior[72:104] = hashlib.sha256(original).digest()
                            prior[112:120] = len(original).to_bytes(8, 'little')
                            prior[120:152] = hashlib.sha256(prior[:120] + original).digest()
                            prior.extend(original)
                            (work / 'synthetic-prior-recovery.klr').write_bytes(prior)
                            checked([str(ROOT / 'target/release/examples/storage_fault_harness'), '--recovery-envelope', str(work / 'synthetic-prior-recovery.klr'), str(work / 'synthetic-recovery.klr')], stage='recovery envelope 48 actual SIGKILL/recovery/bounded reopen points')
                            envelope_fault_points = 48
                    compare_engine([str(SDK), str(DLL), 'compare-fields' if args.staged_fields else 'compare-edit', str(work), profile, mode], stage=f'KeePass exact edit/history/attachment semantics {profile}/{mode}')
                    checked([str(SDK), str(DLL), 'resave-edit', str(work), profile, mode], stage='KeePass independently resaves edited output')
                    compare_engine([str(SDK), str(DLL), 'compare-fields-resaved' if args.staged_fields else 'compare-edited-resaved', str(work), profile, mode], stage=f'KeePass edited resave fidelity {profile}/{mode}')
                    core_check(output, mode, work)
                    core_check(work / 'independent-edited.kdbx', mode, work)
                    after_xml = xc_export(XC, output, auth, secret)
                    after_pool = xc_attachments(output, after_xml, auth, secret, work)
                    expected = expected_edit(before_xml, after_xml, args.staged_fields)
                    if normalize(expected, before_pool) != normalize(after_xml, after_pool):
                        raise RuntimeError('KeePassXC edited semantic comparison failed')
                    if (work / 'input.kdbx').read_bytes() != original:
                        raise RuntimeError('Synthetic source changed')
                    cases.append({'profile': profile, 'credentials': mode, 'source_sha256': hashlib.sha256(original).hexdigest(), 'edited_sha256': hashlib.sha256(content).hexdigest(), 'core_edit_fd_commit_backup': 'passed', 'keepass_exact_edit_and_chronological_history_bytes': 'passed', 'keepass_resave_core_bounded_reopen': 'passed', 'keepassxc_edit_semantics_and_current_attachment_bytes': 'passed', 'source_unchanged': True})
    print(json.dumps({'encoder': 'formal_native_local_abi' if args.local_product else 'formal_durable_recovery' if args.recoverable else 'formal_authorized_directory' if args.authorized_directory else 'formal_staged_fields' if args.staged_fields else 'formal_session_key' if args.session_key else 'synthetic_credentials', 'engine': engine, 'keepassxc_version': checked([XC, '--version']).stdout.decode().strip(), 'synthetic': True, 'cases': cases, 'case_count': len(cases), 'edited_candidate_sigkill_points': fault_points, 'edited_candidate_sigkill_scope': 'storage path/FD/authorized create/replace; exact original/candidate bytes and bounded reopen, not persistent Core ledger' if args.authorized_directory else 'storage path/FD create/replace; exact original/candidate bytes and bounded reopen, not persistent Core ledger', 'recovery_envelope_sigkill_points': envelope_fault_points, 'native_local_qualification': native, 'durable_recovery': args.recoverable, 'scope': 'Core + formal filename-bound authorized-directory adapter with Core fence; no Native joint fence or actual sandbox proof' if args.authorized_directory else 'Core + borrowed FD; no Native joint fence or actual sandbox proof', 'expected_edit': 'first UUID six fields, password/custom protected, single appended pre-edit history' if args.staged_fields else 'exactly first UUID title, preserved protection, append pre-edit history, current modification timestamp', 'limits': ['KeePass is unchanged official headless engine, not packaged GUI', 'XC reserved _LAST_MODIFIED normalization as separately scoped in its baseline probe', 'resource/security/performance/production writer gates pending']}))

if __name__ == '__main__':
    main()
