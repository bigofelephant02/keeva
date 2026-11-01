#!/usr/bin/env python3
"""Verify only the fixed Release67 single-panel copy/backup observations."""
import json
from pathlib import Path
import tempfile
import xml.etree.ElementTree as ET
import verify_typed_recovery_copy_gui as recovery
from verify_keepass_preservation import XC, xc_export, xc_attachments
from verify_typed_master_password import digest, engine_record, safe_file
from verify_history_gui import current_bytes, entry_histories, SECRET
from verify_preservation import algorithm_parameters

WORK = recovery.ROOT / 'target/ui-acceptance/typed-recovery-copy66'
COPY_FLAGS = ('one_panel', 'copy_created', 'original_unchanged',
              'exact_encrypted_draft_archived', 'copy_switch_succeeded', 'cold_unlock')
BACKUP_FLAGS = ('canceled_destination_unchanged', 'one_panel', 'copy_created', 'original_unchanged')


def verify():
    recovery.WORK = WORK
    recovery.validate()
    state = json.loads(safe_file(WORK, 'state.json').read_text())
    for key, flags in [('single_destination67_fixed', COPY_FLAGS),
                       ('single_destination67_backup', BACKUP_FLAGS)]:
        observed = state.get(key, {})
        if not all(observed.get(flag) is True for flag in flags):
            raise RuntimeError('Required single-panel GUI observations incomplete: ' + key)
    witness_sha = state['single_destination67_backup'].get('source_witness_sha256')
    if not isinstance(witness_sha, str) or len(witness_sha) != 64 or digest(safe_file(WORK, 'output/backup-source-witness.kdbx')) != witness_sha:
        raise RuntimeError('Pinned backup source witness changed or missing')
    if state.get('faults_restored') is not True:
        raise RuntimeError('Restored faults must be confirmed')
    for name in ('working-source.kdbx', 'working-detached.kdbx'):
        if digest(safe_file(WORK, name)) != recovery.base.SOURCE_SHA:
            raise RuntimeError('Original working ciphertext changed')
    receipt_path = WORK / 'single-destination-verification.json'
    if receipt_path.exists():
        raise RuntimeError('Independent receipt already exists')
    # Capture the engine actually used here; earlier GUI preparation used the old
    # fixed-work comparator, so its assembly hash is intentionally not reused.
    engine = engine_record()
    baseline = safe_file(WORK, 'input.kdbx')
    before = xc_export(XC, baseline, [], SECRET)
    tree = ET.fromstring(before)
    expected_bytes, count = current_bytes(baseline, before)
    histories = entry_histories(tree)
    header_before, kdf_before = algorithm_parameters(baseline.read_bytes())
    snapshots = []
    for phase, output in [('source', 'output/source-copy.kdbx'),
                          ('backup', 'output/single-dialog-backup.kdbx')]:
        recovery.command('compare-typed-recovery-copy', phase)
        recovery.command('resave-typed-recovery-copy', phase)
        recovery.command('compare-typed-recovery-copy', phase, 'resaved')
        for name in (output, 'independent-' + phase + '.kdbx'):
            path = safe_file(WORK, name)
            header, kdf = algorithm_parameters(path.read_bytes())
            if (header[2], header[3]) != (header_before[2], header_before[3]) or {k:v for k,v in kdf.items() if k != b'S'} != {k:v for k,v in kdf_before.items() if k != b'S'}:
                raise RuntimeError('Cipher/compression/KDF changed')
            xml = xc_export(XC, path, [], SECRET)
            actual = ET.fromstring(xml)
            if recovery.base.counts(actual) != recovery.base.counts(tree) or entry_histories(actual) != histories:
                raise RuntimeError('Current or historical payload differs')
            with tempfile.TemporaryDirectory(prefix='keeplune-single-destination-attachments-') as temporary:
                xc_attachments(path, xml, [], SECRET, Path(temporary), expected_exports=count, expected_bytes=expected_bytes)
            snapshots.append({'file':name, 'sha256':digest(path), 'complete_canonical':'passed',
                              'xc_attachment_bytes':'passed', 'all_history_and_metadata':'passed',
                              'cipher_compression_kdf':'passed'})
    if engine_record() != engine:
        raise RuntimeError('Independent engine changed during verification')
    receipt = {'synthetic_only':True, 'candidate':67, 'source_sha256':recovery.base.SOURCE_SHA,
               'engine':engine, 'backup_source_witness_sha256':witness_sha, 'normalizer_changed':False, 'original_ciphertexts_unchanged':True,
               'snapshots':snapshots, 'snapshot_count':len(snapshots),
               'observations':{key:state[key] for key in ('single_destination67_fixed','single_destination67_backup')},
               'scope':'single-panel source recovery copy and manual backup only; not detached/fault matrix'}
    with receipt_path.open('x') as output:
        json.dump(receipt, output, indent=2)
        output.write('\n')
    return receipt


if __name__ == '__main__':
    result = verify()
    print(json.dumps({'synthetic_only':True, 'passed':True, 'snapshot_count':result['snapshot_count']}))
