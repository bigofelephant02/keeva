#!/usr/bin/env python3
"""SIGKILL only an exactly identified synthetic Sandbox helper, then cold-recover."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import errno
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import time
import uuid
import xml.etree.ElementTree as ET
import verify_mac_local_product as base

MODES = ['password', 'combo', 'keyfile-only', 'empty-combo']
CHECKPOINT_STAGES = ['private_workspace_opened', 'bookmarks_restored', 'durable_draft_checkpoint']


def valid_checkpoint(value, saved):
    return (isinstance(value, dict) and value.get('schema_version') == 1
            and value.get('event') == 'durable_draft_checkpoint'
            and value.get('run_id') == saved['run_id']
            and value.get('credential_mode') == saved['credential_mode']
            and type(value.get('pid')) is int and value['pid'] > 1
            and value.get('outside_write_denied_before_scope') is True
            and type(value.get('negative_probe_errno')) is int
            and value['negative_probe_errno'] in [errno.EPERM, errno.EACCES]
            and value.get('observations') == CHECKPOINT_STAGES)


def crash():
    saved = base.state()
    reports = base.WORK/'reports'; reports.mkdir(exist_ok=True)
    checkpoint_path = reports/(saved['run_id']+'-crash-checkpoint.json')
    proof = reports/(saved['run_id']+'-crash.json')
    if checkpoint_path.exists() or proof.exists():
        raise SystemExit('Crash report exists; prepare a fresh run')
    arguments = ['select', saved['directory'], saved['run_id'], saved['source_sha256'], saved['credential_mode'], '--crash-after-draft']
    launcher = subprocess.Popen(['open', '-W', '-n', str(base.APP), '--stdout', str(checkpoint_path),
                                 '--stderr', str(reports/(saved['run_id']+'-crash.stderr')), '--args', *arguments], cwd=base.ROOT)
    deadline = time.monotonic() + 180
    checkpoint = None
    while time.monotonic() < deadline:
        if checkpoint_path.exists():
            try:
                checkpoint = json.loads(checkpoint_path.read_text())
                break
            except (json.JSONDecodeError, UnicodeDecodeError):
                pass
        if launcher.poll() is not None:
            raise SystemExit('Helper ended without a durable crash checkpoint')
        time.sleep(0.1)
    if not valid_checkpoint(checkpoint, saved):
        raise SystemExit('Missing or invalid crash checkpoint; no process was signalled')
    pid = checkpoint['pid']
    executable = base.APP/'Contents/MacOS/LocalProductHarness'
    expected = ' '.join([str(executable), *arguments])
    observed = subprocess.run(['ps', '-ww', '-p', str(pid), '-o', 'command='], capture_output=True, text=True, check=True).stdout.strip()
    if observed != expected:
        raise SystemExit('PID/argv mismatch; no process was signalled')
    os.kill(pid, signal.SIGKILL)
    launcher.wait(timeout=30)
    for _ in range(100):
        observed = subprocess.run(['ps', '-p', str(pid), '-o', 'pid='], capture_output=True)
        if observed.returncode != 0:
            break
        time.sleep(0.05)
    else:
        raise SystemExit('Signalled helper has not exited')
    after = hashlib.sha256((Path(saved['directory'])/'vault.kdbx').read_bytes()).hexdigest()
    if after != saved['source_sha256']:
        raise SystemExit('SIGKILL changed the original ciphertext')
    proof.write_text(json.dumps({'run_id': saved['run_id'], 'credential_mode': saved['credential_mode'],
        'checkpoint': checkpoint, 'exact_pid_argv_verified': True, 'controller_sent_sigkill': True,
        'process_exit_observed': True, 'source_sha256': after, 'source_unchanged_after_kill': True}, indent=2)+'\n')
    print(json.dumps({'sigkill_verified': True, 'source_unchanged': True, 'credential_mode': saved['credential_mode']}))


def verified_case(saved, cli):
    run_id, mode = saved['run_id'], saved['credential_mode']
    root = base.WORK/'fixtures'/run_id
    if str(uuid.UUID(run_id)) != run_id or root.is_symlink() or (root/'.synthetic-workspace').read_bytes() != b'Keeplune synthetic storage workspace v1\n':
        raise SystemExit('Unknown crash fixture')
    reports = base.WORK/'reports'
    proof = json.loads((reports/(run_id+'-crash.json')).read_text())
    restore = json.loads((reports/(run_id+'-restore.json')).read_text())
    if (proof.get('run_id') != run_id or proof.get('credential_mode') != mode
            or not valid_checkpoint(proof.get('checkpoint'), saved)
            or not all(proof.get(field) is True for field in ['exact_pid_argv_verified', 'controller_sent_sigkill',
                'process_exit_observed', 'source_unchanged_after_kill'])
            or proof.get('source_sha256') != saved['source_sha256']
            or not base.valid_result(restore, 'restore', run_id, mode)):
        raise SystemExit('Incomplete crash/restore observations')
    database = root/'vault.kdbx'
    final = hashlib.sha256(database.read_bytes()).hexdigest()
    if final == saved['source_sha256']:
        raise SystemExit('Restored edit was not saved')
    auth = [] if mode == 'password' else ['-k', str(root/'vault.keyx')]
    if mode == 'keyfile-only': auth += ['--no-password']
    secret = b'\n' if mode in ['keyfile-only', 'empty-combo'] else b'fixture-only\n'
    result = subprocess.run([str(cli), 'export', '-f', 'xml', *auth, str(database)], input=secret, capture_output=True, timeout=60)
    if result.returncode: raise SystemExit('Independent crash recovery reopen failed')
    try:
        model = ET.fromstring(result.stdout)
    except ET.ParseError: raise SystemExit('Invalid independent recovery export')
    titles = [entry.findtext('String[Key="Title"]/Value') for entry in model.findall('Root/Group/Entry')]
    if 'synthetic-cold-recovery' not in titles or 'synthetic-explicit-discard' in titles:
        raise SystemExit('Independent recovered/discarded value mismatch')
    if hashlib.sha256(database.read_bytes()).hexdigest() != final:
        raise SystemExit('Independent reader changed ciphertext')
    return {'status': 'passed', 'synthetic_only': True, 'run_id': run_id, 'credential_mode': mode,
            'source_sha256': saved['source_sha256'], 'final_sha256': final, 'crash': proof, 'restore': restore,
            'independent_keepassxc_recovered_value_verified': True, 'discarded_value_not_persisted': True}


def collect(cli):
    saved = base.state()
    output = base.WORK/('crash-evidence-'+saved['credential_mode']+'.json')
    output.write_text(json.dumps({'status': 'incomplete'})+'\n')
    case = verified_case(saved, cli)
    output.write_text(json.dumps(case, indent=2)+'\n')
    print(json.dumps({'status': 'passed', 'credential_mode': saved['credential_mode']}))


def matrix(cli):
    output = base.WORK/'crash-matrix-evidence.json'
    output.write_text(json.dumps({'status': 'incomplete'})+'\n')
    cases = []
    for mode in MODES:
        prior = json.loads((base.WORK/('crash-evidence-'+mode+'.json')).read_text())
        if prior.get('status') != 'passed' or prior.get('credential_mode') != mode:
            raise SystemExit('Incomplete crash matrix case')
        case = verified_case(prior, cli)
        if case['final_sha256'] != prior['final_sha256']:
            raise SystemExit('Crash case changed since collection')
        cases.append(case)
    evidence = {'status': 'passed', 'synthetic_only': True, 'cases': cases,
                'limits': ['SIGKILL after durable draft acceptance; no orderly lock/shutdown before kill',
                           'does not cover SIGKILL during temporary write/fsync/rename or physical power loss',
                           'single development AES KDF KDBX 4.1 fixture; not full F2 release approval']}
    output.write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps({'status': 'passed', 'sigkill_credential_cases': len(cases)}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['prepare', 'crash', 'restore', 'collect', 'collect-matrix'])
    parser.add_argument('--credential-mode', choices=MODES, default='password')
    parser.add_argument('--keepassxc', type=Path, default=Path('/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli'))
    args = parser.parse_args()
    if args.phase == 'prepare': base.prepare(args.credential_mode)
    elif args.phase == 'crash': crash()
    elif args.phase == 'collect': collect(args.keepassxc)
    elif args.phase == 'collect-matrix': matrix(args.keepassxc)
    else:
        saved = base.state(); reports = base.WORK/'reports'
        report = reports/(saved['run_id']+'-restore.json')
        if report.exists(): raise SystemExit('Restore report exists; prepare a fresh run')
        base.run(['open', '-W', '-n', base.APP, '--stdout', report, '--stderr', reports/(saved['run_id']+'-restore.stderr'),
                  '--args', 'restore', saved['directory'], saved['run_id'], saved['source_sha256'], saved['credential_mode']])


if __name__ == '__main__': main()
