#!/usr/bin/env python3
"""Compile/run Swift output-capability probe against an existing archive and four synthetic C-ABI fixtures. Never runs Cargo."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
ROOT=Path(__file__).resolve().parents[1]
SOURCES=['native/apple/FileAccess.swift','native/apple/WriteDirectoryAccess.swift',
         'native/apple/ReadSourceBinding.swift','native/apple/LocalWriteBinding.swift',
         'native/apple/RecoveryWorkspace.swift','native/apple/OutputScopeBinding.swift',
         'native/apple/NewVaultBinding.swift',
         'foundation/harness/output_scope_provider_smoke.swift']

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive',type=Path,default=ROOT/'target/local-product/release/libvault_native.a')
    parser.add_argument('fixtures',type=Path,nargs=4,help='make_fixture outputs in password/combo/keyfile-only/empty-combo order')
    args=parser.parse_args()
    archive=args.archive.resolve()
    if not archive.is_file() or any(not p.is_file() or p.is_symlink() or p.stat().st_size>32*1024*1024 for p in args.fixtures):
        raise RuntimeError('Existing qualified archive and bounded synthetic fixture files required')
    directory=ROOT/'target/local-product';directory.mkdir(parents=True,exist_ok=True)
    binary=directory/'output-scope-provider-smoke'
    result=subprocess.run(['swiftc','-swift-version','6','-warnings-as-errors','-parse-as-library',
                           *[str(ROOT/p) for p in SOURCES],'-I',str(ROOT/'crates/vault_native/include'),
                           str(archive),'-o',str(binary)],cwd=ROOT,capture_output=True,timeout=120)
    (directory/'output-scope-provider-build.log').write_bytes(result.stdout+result.stderr)
    if result.returncode:raise RuntimeError('Swift capability probe compilation failed; internal log retained')
    result=subprocess.run([str(binary),*[str(p.resolve()) for p in args.fixtures]],cwd=ROOT,capture_output=True,timeout=120)
    (directory/'output-scope-provider-run.log').write_bytes(result.stdout+result.stderr)
    expected=b'PASS: output provider owned callbacks, borrowed lease, four readonly credential registrations, replacement and exact close\n'
    if result.returncode or result.stdout!=expected:raise RuntimeError('Swift capability probe failed; internal log retained')
    print(json.dumps({'synthetic_only':True,'main_abi':24,'archive_sha256':hashlib.sha256(archive.read_bytes()).hexdigest(),
                      'provider_owned_callbacks':'passed','borrowed_scope_lifetime':'passed',
                      'four_credentials_readonly_registration':'passed','replacement_exact_close':'passed',
                      'attachment_export_business_invoked':False}))
if __name__=='__main__':main()
