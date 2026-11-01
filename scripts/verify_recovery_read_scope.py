#!/usr/bin/env python3
"""Check the Swift private recovery scope against a built archive, without Cargo."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
ROOT=Path(__file__).resolve().parents[1]
SOURCES=['native/apple/FileAccess.swift','native/apple/WriteDirectoryAccess.swift',
         'native/apple/ReadSourceBinding.swift','native/apple/LocalWriteBinding.swift',
         'native/apple/RecoveryWorkspace.swift','native/apple/RecoveryReadScopeBinding.swift',
         'native/apple/RecoveryCatalogScopeBinding.swift',
         'foundation/harness/recovery_read_scope_smoke.swift']
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive',type=Path,default=ROOT/'target/local-product/release/libvault_native.a')
    parser.add_argument('fixtures',type=Path,nargs=4)
    args=parser.parse_args();archive=args.archive.resolve()
    if not archive.is_file() or any(not p.is_file() or p.is_symlink() or not 0<p.stat().st_size<=32*1024*1024 for p in args.fixtures):
        raise RuntimeError('Existing archive and bounded synthetic fixture files required')
    work=ROOT/'target/local-product';work.mkdir(parents=True,exist_ok=True);binary=work/'recovery-read-scope-smoke'
    result=subprocess.run(['swiftc','-swift-version','6','-warnings-as-errors','-parse-as-library',
                           *[str(ROOT/p) for p in SOURCES],'-I',str(ROOT/'crates/vault_native/include'),str(archive),'-o',str(binary)],cwd=ROOT,capture_output=True,timeout=120)
    (work/'recovery-read-scope-build.log').write_bytes(result.stdout+result.stderr)
    if result.returncode:raise RuntimeError('Recovery scope compilation failed; scoped log retained')
    result=subprocess.run([str(binary),*[str(p.resolve()) for p in args.fixtures]],cwd=ROOT,capture_output=True,timeout=120)
    (work/'recovery-read-scope-run.log').write_bytes(result.stdout+result.stderr)
    if result.returncode or result.stdout!=b'PASS: recovery read owned callbacks, private borrowed lease, four encrypted source registrations and exact close\n':
        raise RuntimeError('Recovery scope verification failed; scoped log retained')
    print(json.dumps({'synthetic_only':True,'main_abi':22,'recovery_read_scope_abi':1,
                      'archive_sha256':hashlib.sha256(archive.read_bytes()).hexdigest(),
                      'owned_callbacks_and_borrowed_scope':'passed','four_encrypted_source_registrations':'passed',
                      'replacement_and_exact_close':'passed','typed_recovery_business_invoked':False}))
if __name__=='__main__':main()
