#!/usr/bin/env python3
"""Ordinary Save As on rich synthetic4.1, independent exact comparison."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS
import hashlib
import json
import os
import re
import shlex
import subprocess
import tempfile
from pathlib import Path
from verify_local_product import ROOT, checked
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments

def probe(args):
    result=subprocess.run(args,cwd=ROOT,capture_output=True,timeout=120)
    if result.returncode:
        safe=[line for line in result.stderr.decode(errors='replace').splitlines() if re.fullmatch(r'SAVE_AS_(?:INVARIANT|CORE)_[0-9]+|MANAGEMENT_FAILURE_[0-9]+|SaveAs comparison failed: [A-Za-z/]+',line)]
        raise RuntimeError('Synthetic Save As verification failed: '+'; '.join(safe))
    return result

def main():
    engine=json.loads(checked(['python3','scripts/verify_keepass_engine.py']).stdout)
    target=ROOT/'target/local-product'
    checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features','local-product','--release','--target-dir',str(target)])
    binary=target/'save-as-smoke'
    sources=['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift','SaveAsBinding.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/legacy_recovery_retirement.swift'),str(ROOT/'foundation/harness/legacy_saved_recovery_cleanup.swift'),str(ROOT/'foundation/harness/legacy_session_copy_prepare.swift'),str(ROOT/'foundation/harness/legacy_recovery_copy_prepare.swift'),str(ROOT/'foundation/harness/save_as_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(binary)])
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-save-as-') as temporary:
        for kdf in ['aes','argon2d','argon2id']:
            for cipher in ['aes','chacha']:
                profile=kdf+'-'+cipher
                for mode in ['password','combo','keyfile','empty-combo']:
                    work=Path(temporary)/(profile+'-'+mode);work.mkdir();(work/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK),str(DLL),'create-fields',str(work),profile,mode])
                    original=(work/'input.kdbx').read_bytes();secret,auth,_=authentication(mode,work)
                    probe([str(binary),str(work),mode])
                    snapshots=[]
                    for phase,file in [('copy','saved-copy.kdbx'),('continued','continued.kdbx'),('conflict','conflict-kept.kdbx'),('recovery','recovered-copy.kdbx'),('detached','detached-copy.kdbx')]:
                        # The comparer uses a stable dedicated snapshot basename.
                        probe([str(SDK),str(DLL),'compare-save-as',str(work),profile,mode,phase])
                        probe([str(SDK),str(DLL),'resave-save-as',str(work),profile,mode,phase])
                        probe([str(SDK),str(DLL),'compare-save-as',str(work),profile,mode,phase,'resaved'])
                        path=work/file;xml=xc_export(XC,path,auth,secret)
                        xc_attachments(path,xml,auth,secret,work)
                        snapshots.append({'phase':phase,'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'keepass_full_fields_history_attachments_and_resave':'passed','keepassxc_attachment_bytes':'passed'})
                    if (work/'input.kdbx').read_bytes()!=original:raise RuntimeError('Original source changed')
                    cases.append({'profile':profile,'credentials':mode,'source_unchanged':True,'snapshots':snapshots})
    print(json.dumps({'synthetic_only':True,'engine':engine,'case_count':len(cases),'cases':cases,'scope':'Formal Native/production Swift ordinary4.1 Save As from dirty current session, exact draft retirement, idempotent finish, newer envelope byte retention, retired grant isolation, real external-save conflict preservation, locked-recovery fresh authentication/copy-only creation, physically missing original with detached fresh-auth recovery, and copied-library continued editing; injected scope backend','limits':['Actual Save As GUI/App Sandbox separate','Existing byte-transaction fault evidence reused','KeePass independent resave normalizes standard-field protection defaults']}))
if __name__=='__main__':main()
