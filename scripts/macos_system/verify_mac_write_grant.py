#!/usr/bin/env python3
"""Isolated ad-hoc App Sandbox directory-write authorization, synthetic directory only.

Select the exact generated folder once; independent cold launches then test read-only
and read-write bookmark restoration. No real databases or user app windows are used.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import uuid

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / 'target/mac-write-grant'
BUNDLE_ID = 'dev.keeplune.foundation.writegrant'
APP = WORK / 'Keelune Write Grant Harness.app'
STATE = WORK / 'state.json'

def run(args): subprocess.run([str(a) for a in args], cwd=ROOT, check=True)

def prepare():
    WORK.mkdir(parents=True, exist_ok=True)
    executable = APP / 'Contents/MacOS/WriteGrantHarness'
    executable.parent.mkdir(parents=True, exist_ok=True)
    run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library', ROOT/'native/apple/FileAccess.swift', ROOT/'native/apple/WriteDirectoryAccess.swift', ROOT/'foundation/harness/write_grant_app.swift', '-o', executable])
    info = {'CFBundleIdentifier': BUNDLE_ID, 'CFBundleName': 'Keelune Write Grant Harness', 'CFBundleExecutable': 'WriteGrantHarness', 'CFBundlePackageType': 'APPL', 'CFBundleVersion': '1', 'CFBundleShortVersionString': '0.1', 'NSHighResolutionCapable': True}
    (APP/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    entitlements = WORK/'entitlements.plist'
    entitlements.write_bytes(plistlib.dumps({'com.apple.security.app-sandbox': True, 'com.apple.security.files.user-selected.read-write': True, 'com.apple.security.files.bookmarks.app-scope': True}))
    run(['codesign', '--force', '--sign', '-', '--entitlements', entitlements, '--identifier', BUNDLE_ID, APP])
    run(['codesign', '--verify', '--strict', APP])
    run_id = str(uuid.uuid4())
    directory = WORK/'fixtures'/run_id
    directory.mkdir(parents=True, mode=0o700)
    marker = b'synthetic-write-directory-v1\n' + run_id.encode() + b'\n'
    (directory/'.keeplune-write-directory-fixture').write_bytes(marker)
    state = {'run_id': run_id, 'directory': str(directory), 'marker_sha256': hashlib.sha256(marker).hexdigest()}
    STATE.write_text(json.dumps(state, indent=2)+'\n')
    print(json.dumps({'prepared': True, 'app': str(APP), 'synthetic_directory': str(directory)}))

def state():
    saved = json.loads(STATE.read_text())
    directory = Path(saved['directory'])
    if directory.parent != WORK/'fixtures' or directory.name != saved['run_id']:
        raise SystemExit('Refuse unknown fixture location')
    if hashlib.sha256((directory/'.keeplune-write-directory-fixture').read_bytes()).hexdigest() != saved['marker_sha256']:
        raise SystemExit('Synthetic marker changed')
    return saved

def collect():
    saved = state()
    support = Path.home()/f'Library/Containers/{BUNDLE_ID}/Data/Library/Application Support/KeepluneWriteGrantHarness'
    results = {}
    for phase in ['select', 'restore-readonly', 'restore-write']:
        file = support/(saved['run_id']+'-'+phase+'.json')
        if file.exists(): results[phase] = json.loads(file.read_text())
    if set(results) != {'select', 'restore-readonly', 'restore-write'}:
        print(json.dumps({'status': 'incomplete', 'results': results})); raise SystemExit(1)
    clean = sorted(p.name for p in Path(saved['directory']).iterdir()) == ['.keeplune-write-directory-fixture']
    passed = clean and all(r.get('passed') and r.get('outside_write_denied_before_grant') for r in results.values())
    evidence = {'status': 'passed' if passed else 'failed', 'synthetic': True, 'signing': 'ad-hoc App Sandbox, read-write user selection and app-scope bookmarks; not Developer ID/Credential Provider', 'marker_sha256': saved['marker_sha256'], 'probe_files_cleaned': clean, 'results': results}
    (WORK/'evidence.json').write_text(json.dumps(evidence, indent=2)+'\n')
    print(json.dumps(evidence))
    if not passed: raise SystemExit(1)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['prepare','select','restore-readonly','restore-write','collect'])
    args = parser.parse_args()
    if args.phase == 'prepare': prepare()
    elif args.phase == 'collect': collect()
    else:
        saved = state()
        run(['open','-W','-n',APP,'--args',args.phase,saved['directory'],saved['run_id'],saved['marker_sha256']])
if __name__ == '__main__': main()
