#!/usr/bin/env python3
"""Formal attachment add/remove/export on rich synthetic4.1, independent exact comparison."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import hashlib
import json
import os
import re
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from verify_local_product import ROOT, checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments

def probe(args):
    result=subprocess.run(args,cwd=ROOT,capture_output=True,timeout=120)
    if result.returncode:
        safe=[line for line in result.stderr.decode(errors='replace').splitlines() if re.fullmatch(r'ATTACHMENT_(?:INVARIANT|CORE)_[0-9]+|MANAGEMENT_FAILURE_[0-9]+|Attachment comparison failed: [A-Za-z/]+',line)]
        raise RuntimeError('Synthetic attachment verification failed: '+'; '.join(safe))
    return result

def main():
    engine=json.loads(checked(['python3','scripts/interop/verify_keepass_engine.py']).stdout)
    target=ROOT/LEGACY_WRITE_TARGET
    checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features',LEGACY_WRITE_FEATURE,'--release','--target-dir',str(target)])
    binary=target/'attachments-smoke'
    sources=['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/attachments_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(binary)])
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-attachments-') as temporary:
        for kdf in ['aes','argon2d','argon2id']:
            for cipher in ['aes','chacha']:
                profile=kdf+'-'+cipher
                for mode in ['password','combo','keyfile','empty-combo']:
                    work=Path(temporary)/(profile+'-'+mode);work.mkdir();(work/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK),str(DLL),'create-fields',str(work),profile,mode])
                    original=(work/'input.kdbx').read_bytes();secret,auth,_=authentication(mode,work)
                    probe([str(binary),str(work),mode])
                    snapshots=[]
                    for phase,file in [(1,'added.kdbx'),(2,'removed.kdbx'),(3,'restored.kdbx')]:
                        probe([str(SDK),str(DLL),'compare-attachments',str(work),profile,mode,str(phase)])
                        probe([str(SDK),str(DLL),'resave-attachments',str(work),profile,mode,str(phase)])
                        probe([str(SDK),str(DLL),'compare-attachments',str(work),profile,mode,str(phase),'resaved'])
                        path=work/file;xml=xc_export(XC,path,auth,secret);tree=ET.fromstring(xml)
                        entry=next(g for g in tree.iter('Group') if g.findtext('Name')=='Nested 合成').find('Entry')
                        if len(entry.findall('History/Entry'))!=2+phase:raise RuntimeError('Independent history count differs')
                        xc_attachments(path,xml,auth,secret,work,expected_exports=3 if phase==1 else 2,
                                       expected_bytes={'shared.bin':bytes([0,1,255,7]),'added.bin':bytes([9,0,253,44])})
                        snapshots.append({'phase':phase,'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'keepass_exact_fields_protection_all_history_binaries_and_resave':'passed','keepassxc_history_and_current_attachment_bytes':'passed'})
                    if (work/'input.kdbx').read_bytes()!=original:raise RuntimeError('Original source changed')
                    cases.append({'profile':profile,'credentials':mode,'source_unchanged':True,'snapshots':snapshots})
    print(json.dumps({'synthetic_only':True,'engine':engine,'case_count':len(cases),'cases':cases,'scope':'Formal Native/production Swift attachment metadata, add/export/remove/save, stale revision/duplicate refusal, lock/recovery, and history restoration; injected scope backend','limits':['Actual attachment GUI/App Sandbox separate','Existing byte-transaction fault evidence reused','KeePass independent resave normalizes standard-field protection defaults']}))
if __name__=='__main__':main()
