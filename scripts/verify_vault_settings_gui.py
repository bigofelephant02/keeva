#!/usr/bin/env python3
"""Prepare/verify four fixed synthetic settings fault branches; never builds or drives GUI."""
import argparse
import datetime
import json
import os
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_keepassxc import ROOT
from verify_typed_master_password import digest, engine_record, safe_file
from verify_history_gui import current_bytes, entry_histories, SECRET
from verify_preservation import algorithm_parameters

WORK = ROOT / 'target/ui-acceptance/vault-settings-faults'
SOURCE = ROOT / 'target/ui-acceptance/history-delete/input.kdbx'
SOURCE_SHA = 'bf4fdf728f382ce9a5690231034f609221c45b29d67522205e30fcf7c5a6f06c'
MARKER = b'KEEPLUNE_SYNTHETIC_VAULT_SETTINGS_FAULTS_V1\n'
CASE_MARKER = b'synthetic-only-v1\n'
CASES = {'cancel': 'cancel', 'prebackup': 'limits', 'retry': 'name-only', 'conflict': 'conflict'}


def no_links(path):
    for item in [path, *path.parents]:
        if item.is_symlink():
            raise RuntimeError('Synthetic evidence symlinks refused')
        if item == ROOT:
            return
    raise RuntimeError('Evidence outside fixed project refused')


def copy_new(source, destination):
    no_links(source)
    no_links(destination.parent)
    with destination.open('xb') as output:
        output.write(source.read_bytes())
    os.chmod(destination, 0o600)


def command(operation, branch, *extra):
    result = subprocess.run([str(SDK), str(DLL), operation, str(WORK / branch), 'aes-aes', 'password', *extra],
                            cwd=ROOT, capture_output=True, timeout=90)
    with (WORK / 'independent.log').open('ab') as log:
        log.write((operation + ' ' + branch + '\n').encode())
        log.write(result.stdout + result.stderr)
    if result.returncode:
        raise RuntimeError('Independent settings check failed; marked log retained')


def counts(tree):
    groups = list(tree.iter('Group'))
    entries = [entry for group in groups for entry in group.findall('Entry')]
    histories = [version for entry in entries for version in entry.findall('History/Entry')]
    return {'groups': len(groups), 'current_entries': len(entries), 'history_versions': len(histories),
            'per_entry_history_counts': sorted(len(entry.findall('History/Entry')) for entry in entries),
            'current_fields': sum(len(entry.findall('String')) for entry in entries),
            'historical_fields': sum(len(entry.findall('String')) for entry in histories),
            'current_attachments': sum(len(entry.findall('Binary')) for entry in entries),
            'historical_attachments': sum(len(entry.findall('Binary')) for entry in histories),
            'protected_current_and_history_fields': sum((value.get('Protected') or value.get('ProtectInMemory') or '').lower() == 'true'
                for entry in entries + histories for value in entry.findall('String/Value')),
            'custom_icons': len(tree.findall('Meta/CustomIcons/Icon')),
            'deleted_objects': len(tree.findall('Root/DeletedObjects/DeletedObject')),
            'metadata_element_counts': {tag: len(tree.findall('Meta/' + tag)) for tag in
                ['CustomData/Item', 'CustomIcons/Icon', 'Binaries/Binary', 'MemoryProtection', 'HistoryMaxItems', 'HistoryMaxSize']}}


def prepare():
    no_links(SOURCE)
    no_links(WORK)
    if safe_file(SOURCE.parent, '.keeplune-interop-fixture').read_bytes() != CASE_MARKER or digest(SOURCE) != SOURCE_SHA:
        raise RuntimeError('Pinned independent XC synthetic source differs')
    engine = engine_record()
    WORK.mkdir(mode=0o700, parents=True, exist_ok=True)
    if any(WORK.iterdir()):
        raise RuntimeError('New empty fixed workspace required; existing evidence never overwritten')
    os.chmod(WORK, 0o700)
    with (WORK / '.marker').open('xb') as output:
        output.write(MARKER)
    xml = xc_export(XC, SOURCE, [], SECRET)
    tree = ET.fromstring(xml)
    initial = counts(tree)
    if initial['per_entry_history_counts'] != [0, 3]:
        raise RuntimeError('Pinned rich source history differs')
    old_limits = {key: int(tree.findtext('Meta/' + key)) for key in ['HistoryMaxItems', 'HistoryMaxSize']}
    if old_limits['HistoryMaxItems'] == 4 or old_limits['HistoryMaxSize'] == 1048576:
        raise RuntimeError('Both proposed history settings must really change')
    cases = {}
    for branch, mode in CASES.items():
        case = WORK / branch
        case.mkdir(mode=0o700)
        with (case / '.keeplune-interop-fixture').open('xb') as output:
            output.write(CASE_MARKER)
        copy_new(SOURCE, case / 'input.kdbx')
        copy_new(SOURCE, case / 'working.kdbx')
        cases[branch] = {'input_sha256': SOURCE_SHA, 'working_sha256_before': SOURCE_SHA,
                         'mode': mode, 'gui_verified': False}
    command('prepare-vault-settings-external', 'conflict')
    external = safe_file(WORK / 'conflict', 'external.kdbx')
    if digest(external) == SOURCE_SHA:
        raise RuntimeError('External replacement must have genuinely different ciphertext')
    cases['conflict']['external_sha256'] = digest(external)
    state = {'synthetic_only': True, 'engine': engine, 'source': str(SOURCE.relative_to(ROOT)),
             'source_sha256': SOURCE_SHA, 'source_counts': initial, 'source_history_limits': old_limits,
             'source_kdbx_version_hex': hex(int.from_bytes(SOURCE.read_bytes()[8:12], 'little')),
             'normalizer_changed': False, 'prepared_at_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
             'cases': cases,
             'gui': {'cancel': {'authorization_cancelled': False},
                     'prebackup': {'backup_failure_blocked': False, 'input_retained': False,
                                   'backup_directory_restored': False, 'high_risk_points': []},
                     'retry': {'candidate_accepted_before_save_failure': False, 'failure_kept_original_cipher': False,
                               'retry_saved_without_restaging': False},
                     'conflict': {'external_replacement_observed': False, 'conflict_refused': False}}}
    with (WORK / 'state.json').open('x') as output:
        json.dump(state, output, indent=2)
        output.write('\n')
    return state


def verify():
    no_links(WORK)
    if safe_file(WORK, '.marker').read_bytes() != MARKER:
        raise RuntimeError('Fixed synthetic marker missing')
    state = json.loads(safe_file(WORK, 'state.json').read_text())
    if engine_record() != state['engine'] or (WORK / 'verification.json').exists():
        raise RuntimeError('Independent engine changed or verification already completed')
    if digest(SOURCE) != SOURCE_SHA:
        raise RuntimeError('Pinned source changed')
    for branch in CASES:
        case = WORK / branch
        no_links(case)
        if safe_file(case, '.keeplune-interop-fixture').read_bytes() != CASE_MARKER or digest(safe_file(case, 'input.kdbx')) != SOURCE_SHA:
            raise RuntimeError('Case baseline changed')
        flags = state['gui'][branch]
        for key, value in flags.items():
            if key != 'high_risk_points' and value is not True:
                raise RuntimeError('Actual GUI fault evidence incomplete: ' + branch + '/' + key)
    for branch, file in [('cancel', 'working.kdbx'), ('prebackup', 'blocked.kdbx'), ('retry', 'pending.kdbx')]:
        if digest(safe_file(WORK / branch, file)) != SOURCE_SHA:
            raise RuntimeError('Rejected/cancelled save changed the original ciphertext')
    for branch in ['prebackup', 'retry']:
        if digest(safe_file(WORK / branch, 'working.kdbx')) != digest(safe_file(WORK / branch, 'saved.kdbx')):
            raise RuntimeError('Working copy differs from captured saved result')
    external_sha = state['cases']['conflict']['external_sha256']
    for file in ['external.kdbx', 'working.kdbx', 'conflict-kept.kdbx']:
        if digest(safe_file(WORK / 'conflict', file)) != external_sha:
            raise RuntimeError('External replacement was changed or overwritten')
    points = state['gui']['prebackup']['high_risk_points']
    if not isinstance(points, list) or not points:
        raise RuntimeError('Exact pre-change high-risk protection point required')
    for name in points:
        if digest(safe_file(WORK / 'prebackup', name)) != SOURCE_SHA:
            raise RuntimeError('Protection point differs from complete original ciphertext')
    before_xml = xc_export(XC, SOURCE, [], SECRET)
    expected_bytes, attachment_count = current_bytes(SOURCE, before_xml)
    snapshots = []
    for branch, mode in CASES.items():
        command('compare-vault-settings-faults', branch, mode)
        file = 'working.kdbx' if branch == 'cancel' else 'conflict-kept.kdbx' if branch == 'conflict' else 'saved.kdbx'
        independent = WORK / branch / ('independent-' + file)
        if independent.exists():
            # A separately requested early branch check may already have made
            # its independent save. Reuse only its exact sealed artifacts; the
            # full comparison and XC byte checks still run again below.
            partial = json.loads(safe_file(WORK / branch, 'partial-verification.json').read_text())
            recorded = {item['file']: item for item in partial.get('snapshots', [])}
            if (partial.get('case') != branch or partial.get('engine') != state['engine']
                or partial.get('normalizer_changed') is not False
                or any(name not in recorded or recorded[name].get('full_canonical') != 'passed'
                       or digest(safe_file(WORK / branch, name)) != recorded[name]['sha256']
                       for name in [file, 'independent-' + file])):
                raise RuntimeError('Existing independent output lacks matching partial provenance')
        else:
            command('resave-vault-settings-faults', branch, mode)
        command('compare-vault-settings-faults', branch, mode, 'resaved')
        for name in [file, 'independent-' + file]:
            path = safe_file(WORK / branch, name)
            source_header, source_kdf = algorithm_parameters(SOURCE.read_bytes())
            actual_header, actual_kdf = algorithm_parameters(path.read_bytes())
            if (actual_header[2] != source_header[2] or actual_header[3] != source_header[3]
                or {key: value for key, value in actual_kdf.items() if key != b'S'} !=
                   {key: value for key, value in source_kdf.items() if key != b'S'}):
                raise RuntimeError('Unrequested cipher, compression or KDF configuration changed')
            xml = xc_export(XC, path, [], SECRET)
            tree = ET.fromstring(xml)
            if counts(tree) != state['source_counts'] or entry_histories(tree) != entry_histories(ET.fromstring(before_xml)):
                raise RuntimeError('Settings operation changed current/history payload counts')
            limits = {key: int(tree.findtext('Meta/' + key)) for key in ['HistoryMaxItems', 'HistoryMaxSize']}
            expected_limits = {'HistoryMaxItems': 4, 'HistoryMaxSize': 1048576} if branch == 'prebackup' else state['source_history_limits']
            if limits != expected_limits:
                raise RuntimeError('Observed metadata values differ')
            with tempfile.TemporaryDirectory(prefix='keeplune-settings-attachments-') as temp:
                xc_attachments(path, xml, [], SECRET, Path(temp), expected_exports=attachment_count, expected_bytes=expected_bytes)
            snapshots.append({'case': branch, 'file': name, 'sha256': digest(path), 'keepass_full_canonical': 'passed',
                              'xc_current_attachment_bytes': 'passed', 'history_counts_unchanged': True})
    receipt = {'synthetic_only': True, 'engine': state['engine'], 'normalizer_changed': False,
               'source_sha256': SOURCE_SHA, 'snapshots': snapshots, 'snapshot_count': len(snapshots),
               'exact_high_risk_points': len(points),
               'limits': ['GUI cancellation/failure/retry timing is separately observed; Canonical cannot count callback attempts',
                          'One actual XC AES/AES password fixture, not the complete F2 matrix']}
    with (WORK / 'verification.json').open('x') as output:
        json.dump(receipt, output, indent=2)
        output.write('\n')
    return receipt


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation', choices=['prepare', 'verify'])
    args = parser.parse_args()
    result = prepare() if args.operation == 'prepare' else verify()
    print(json.dumps({'synthetic_only': True, 'operation': args.operation, 'passed': True,
                      'case_count': len(CASES), 'snapshot_count': result.get('snapshot_count')}))
