#!/usr/bin/env python3
"""Internal real Sandbox SIGKILL at formal Native storage transaction checkpoints."""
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

def configure():
    base.WORK = base.ROOT/'target/mac-save-stage'
    base.APP = base.WORK/'Keelune Save Stage Harness.app'
    base.STATE = base.WORK/'state.json'
    base.BUNDLE_ID = 'dev.keeplune.acceptance.savestage'


STAGES = ['private_workspace_opened', 'bookmarks_restored', 'durable_draft_accepted']


def valid_checkpoint(value, saved):
    return (isinstance(value, dict) and value.get('schema_version') == 1
        and value.get('event') == 'save_stage_checkpoint'
        and value.get('run_id') == saved['run_id'] and value.get('credential_mode') == saved['credential_mode']
        and type(value.get('save_stage')) is int and value['save_stage'] == saved['save_stage']
        and 0 <= value['save_stage'] <= 7
        and type(value.get('pid')) is int and value['pid'] > 1
        and value.get('outside_write_denied_before_scope') is True
        and type(value.get('negative_probe_errno')) is int and value['negative_probe_errno'] in [errno.EPERM, errno.EACCES]
        and value.get('observations') == STAGES)


def valid_restore(value, saved):
    stages = ['private_workspace_opened', 'namespace_recovered', 'current_file_bookmark_renewed', 'bookmarks_restored', 'wrong_credentials_rejected']
    if (saved['save_stage'] < 5 and isinstance(value, dict) and isinstance(value.get('observations'), list)
            and 'namespace_recovered_by_explicit_restore' in value['observations']):
        stages = ['private_workspace_opened', 'current_file_bookmark_renewed', 'bookmarks_restored', 'namespace_recovered_by_explicit_restore', 'wrong_credentials_rejected']
    stages += (['cold_draft_restored', 'save_committed', 'independent_native_reopen', 'revoke_regrant']
        if saved['save_stage'] < 5 else ['published_value_authenticated', 'already_saved_draft_identified', 'published_draft_retired_without_rewrite'])
    return (isinstance(value, dict) and value.get('schema_version') == 3 and value.get('phase') == 'restore'
        and value.get('run_id') == saved['run_id'] and value.get('credential_mode') == saved['credential_mode']
        and type(value.get('save_stage')) is int and value['save_stage'] == saved['save_stage']
        and value.get('passed') is True and value.get('synthetic_only') is True
        and value.get('formal_native_and_production_swift') is True
        and value.get('private_container_and_persistent_source') is True
        and value.get('outside_write_denied_before_scope') is True
        and type(value.get('negative_probe_errno')) is int and value['negative_probe_errno'] in [errno.EPERM, errno.EACCES]
        and value.get('observations') == stages and value.get('last_stage') == stages[-1]
        and value.get('failure_line') is None and value.get('native_failure_status') is None)


def crash():
    saved = base.state()
    reports = base.WORK/'reports'; reports.mkdir(exist_ok=True)
    checkpoint_path = reports/(saved['run_id']+'-crash-checkpoint.json')
    proof = reports/(saved['run_id']+'-crash.json')
    if checkpoint_path.exists() or proof.exists():
        raise SystemExit('Crash report exists; prepare a fresh run')
    arguments = ['select', saved['directory'], saved['run_id'], saved['source_sha256'], saved['credential_mode'], '--save-stage='+str(saved['save_stage'])]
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
            raise SystemExit('Helper ended without the exact save-stage checkpoint')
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
    if (after == saved['source_sha256']) != (saved['save_stage'] < 5):
        raise SystemExit('Ciphertext does not match pre/post publication boundary')
    proof.write_text(json.dumps({'run_id': saved['run_id'], 'credential_mode': saved['credential_mode'],
        'checkpoint': checkpoint, 'exact_pid_argv_verified': True, 'controller_sent_sigkill': True,
        'process_exit_observed': True, 'after_kill_sha256': after, 'source_unchanged_after_kill': after == saved['source_sha256'], 'save_stage': saved['save_stage']}, indent=2)+'\n')
    print(json.dumps({'sigkill_verified': True, 'save_stage': saved['save_stage'], 'credential_mode': saved['credential_mode']}))


def verified_case(saved, cli):
    run_id = saved['run_id']
    if str(uuid.UUID(run_id)) != run_id: raise SystemExit('Invalid run identity')
    root = base.WORK/'fixtures'/run_id
    if str(root) != saved['directory'] or root.is_symlink() or (root/'.synthetic-workspace').read_bytes() != b'Keeplune synthetic storage workspace v1\n':
        raise SystemExit('Unknown synthetic fixture')
    reports = base.WORK/'reports'
    proof = json.loads((reports/(run_id+'-crash.json')).read_text())
    restored = json.loads((reports/(run_id+'-restore.json')).read_text())
    if (not valid_checkpoint(proof.get('checkpoint'), saved) or not valid_restore(restored, saved)
        or proof.get('run_id') != run_id or proof.get('credential_mode') != saved['credential_mode']
        or proof.get('save_stage') != saved['save_stage']
        or not all(proof.get(key) is True for key in ['exact_pid_argv_verified', 'controller_sent_sigkill', 'process_exit_observed'])
        or proof.get('source_unchanged_after_kill') is not (saved['save_stage'] < 5)
        or (proof.get('after_kill_sha256') == saved['source_sha256']) != (saved['save_stage'] < 5)):
        raise SystemExit('Incomplete exact-stage crash/restore evidence')
    root = Path(saved['directory']); database = root/'vault.kdbx'
    final = hashlib.sha256(database.read_bytes()).hexdigest()
    if final == saved['source_sha256'] or (saved['save_stage'] >= 5 and final != proof['after_kill_sha256']):
        raise SystemExit('Final publication/recovery bytes mismatch')
    mode = saved['credential_mode']
    auth = [] if mode == 'password' else ['-k', str(root/'vault.keyx')]
    if mode == 'keyfile-only': auth += ['--no-password']
    secret = b'\n' if mode in ['keyfile-only', 'empty-combo'] else b'fixture-only\n'
    result = subprocess.run([str(cli), 'export', '-f', 'xml', *auth, str(database)], input=secret, capture_output=True, timeout=60)
    if result.returncode: raise SystemExit('Independent client reopen failed')
    try: model = ET.fromstring(result.stdout)
    except ET.ParseError: raise SystemExit('Independent export invalid')
    titles = [entry.findtext('String[Key="Title"]/Value') for entry in model.findall('Root/Group/Entry')]
    if 'synthetic-cold-recovery' not in titles or 'synthetic-explicit-discard' in titles:
        raise SystemExit('Independent current value mismatch')
    if hashlib.sha256(database.read_bytes()).hexdigest() != final: raise SystemExit('Independent reader changed bytes')
    return {'status': 'passed', 'synthetic_only': True, **saved, 'final_sha256': final,
        'crash': proof, 'restore': restored, 'independent_keepassxc_reopen_and_value': True,
        'limits': ['process SIGKILL at synchronous checkpoint; not physical power loss or full F2 approval']}


def collect(cli):
    saved = base.state()
    output = base.WORK/('evidence-'+saved['credential_mode']+'-'+str(saved['save_stage'])+'.json')
    output.write_text(json.dumps({'status': 'incomplete'})+'\n')
    evidence = verified_case(saved, cli)
    output.write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps({'status': 'passed', 'credential_mode': saved['credential_mode'], 'save_stage': saved['save_stage']}))


def matrix(cli, mode):
    output = base.WORK/('matrix-'+mode+'.json')
    output.write_text(json.dumps({'status': 'incomplete'})+'\n')
    cases = []
    for stage in range(8):
        prior = json.loads((base.WORK/('evidence-'+mode+'-'+str(stage)+'.json')).read_text())
        if prior.get('status') != 'passed' or prior.get('save_stage') != stage or prior.get('credential_mode') != mode:
            raise SystemExit('Incomplete stage matrix')
        case = verified_case(prior, cli)
        if case['final_sha256'] != prior['final_sha256']: raise SystemExit('Collected output changed')
        cases.append(case)
    output.write_text(json.dumps({'status': 'passed', 'synthetic_only': True, 'credential_mode': mode, 'cases': cases,
        'limits': ['single development AES KDF KDBX 4.1 credential mode', 'explicit directory grant renews file bookmark after atomic replacement; main GUI startup fallback not proven',
        'SIGKILL is not physical power loss or full F2 release approval']}, indent=2)+'\n')
    print(json.dumps({'status': 'passed', 'save_stages': len(cases), 'credential_mode': mode}))


def main():
    configure()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['prepare', 'crash', 'restore', 'collect', 'collect-matrix'])
    parser.add_argument('--stage', type=int, choices=range(8), default=0)
    parser.add_argument('--credential-mode', choices=['password', 'combo', 'keyfile-only', 'empty-combo'], default='password')
    parser.add_argument('--keepassxc', type=Path, default=Path('/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli'))
    args = parser.parse_args()
    if args.phase == 'prepare':
        base.prepare(args.credential_mode, stage_probe=True)
        saved = base.state(); saved['save_stage'] = args.stage
        base.STATE.write_text(json.dumps(saved, indent=2)+'\n')
    elif args.phase == 'crash': crash()
    elif args.phase == 'collect': collect(args.keepassxc)
    elif args.phase == 'collect-matrix': matrix(args.keepassxc, args.credential_mode)
    else:
        saved = base.state(); reports = base.WORK/'reports'
        report = reports/(saved['run_id']+'-restore.json')
        if report.exists(): raise SystemExit('Report already exists')
        base.run(['open', '-W', '-n', base.APP, '--stdout', report, '--stderr', reports/(saved['run_id']+'-restore.stderr'),
            '--args', 'restore', saved['directory'], saved['run_id'], saved['source_sha256'], saved['credential_mode'], '--save-stage='+str(saved['save_stage'])])


if __name__ == '__main__': main()
