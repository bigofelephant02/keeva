#!/usr/bin/env python3
"""Swift shared/provisional writer ownership against an existing qualified Native archive; no Cargo."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
ROOT=Path(__file__).resolve().parents[1]
SOURCES=['native/apple/FileAccess.swift','native/apple/WriteDirectoryAccess.swift',
         'native/apple/ReadSourceBinding.swift','native/apple/LocalWriteBinding.swift',
         'native/apple/RecoveryWorkspace.swift','foundation/harness/editing_ownership_smoke.swift']

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive',type=Path,default=ROOT/LEGACY_WRITE_TARGET/'release/libvault_native.a')
    parser.add_argument('fixture',type=Path,help='synthetic password-only make_fixture file')
    args=parser.parse_args();archive=args.archive.resolve();fixture=args.fixture.resolve()
    if not archive.is_file() or not fixture.is_file() or args.fixture.is_symlink() or not 0<fixture.stat().st_size<=32*1024*1024:
        raise RuntimeError('Existing qualified archive and bounded synthetic fixture required')
    work=ROOT/LEGACY_WRITE_TARGET;work.mkdir(parents=True,exist_ok=True);binary=work/'editing-ownership-smoke'
    result=subprocess.run(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',
                           *[str(ROOT/p) for p in SOURCES],'-I',str(ROOT/'crates/vault_native/include'),str(archive),'-o',str(binary)],cwd=ROOT,capture_output=True,timeout=120)
    (work/'editing-ownership-build.log').write_bytes(result.stdout+result.stderr)
    if result.returncode:raise RuntimeError('Swift ownership compilation failed; internal log retained')
    result=subprocess.run([str(binary),str(fixture)],cwd=ROOT,capture_output=True,timeout=120)
    (work/'editing-ownership-run.log').write_bytes(result.stdout+result.stderr)
    if result.returncode or result.stdout!=b'PASS: editing shared owner, old-cookie isolation, provisional observer failure and confirmed last-owner close\n':
        raise RuntimeError('Swift ownership verification failed; internal log retained')
    print(json.dumps({'synthetic_only':True,'main_abi':27,'archive_sha256':hashlib.sha256(archive.read_bytes()).hexdigest(),
                      'reused_writer_shared_owner':'passed','old_cookie_isolation':'passed',
                      'provisional_observer_failure':'passed','claimed_last_owner_close':'passed',
                      'typed_authorization_business_executed':False}))
if __name__=='__main__':main()
