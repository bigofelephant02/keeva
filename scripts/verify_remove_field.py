#!/usr/bin/env python3
"""Formal custom-field removal and history restore, independent exact comparison."""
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
        safe=[line for line in result.stderr.decode(errors='replace').splitlines() if re.fullmatch(r'REMOVE_FIELD_(?:INVARIANT|CORE)_[0-9]+|MANAGEMENT_FAILURE_[0-9]+|Field removal comparison failed: [A-Za-z/]+',line)]
        raise RuntimeError('Synthetic field-removal verification failed: '+'; '.join(safe))
    return result

def main():
    engine=json.loads(checked(['python3','scripts/interop/verify_keepass_engine.py']).stdout)
    target=ROOT/LEGACY_WRITE_TARGET
    checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features',LEGACY_WRITE_FEATURE,'--release','--target-dir',str(target)])
    binary=target/'remove-field-smoke'
    sources=['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/remove_field_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(binary)])
    cases=[];faults=0
    with tempfile.TemporaryDirectory(prefix='keeplune-remove-field-') as temporary:
        for kdf in ['aes','argon2d','argon2id']:
            for cipher in ['aes','chacha']:
                profile=kdf+'-'+cipher
                for mode in ['password','combo','keyfile','empty-combo']:
                    work=Path(temporary)/(profile+'-'+mode);work.mkdir();(work/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK),str(DLL),'create-fields',str(work),profile,mode])
                    original=(work/'input.kdbx').read_bytes();secret,auth,_=authentication(mode,work)
                    probe([str(binary),str(work),mode])
                    if profile == 'aes-aes' and mode == 'password':
                        checked([str(ROOT/'target/release/examples/storage_fault_harness'),str(work/'input.kdbx'),str(work/'removed-protected.kdbx')],timeout=180)
                        faults=48
                    snapshots=[]
                    for phase,file in [('1','removed-protected.kdbx'),('2','removed-both.kdbx'),('3','restored-fields.kdbx')]:
                        probe([str(SDK),str(DLL),'compare-removed-fields',str(work),profile,mode,phase])
                        probe([str(SDK),str(DLL),'resave-removed-fields',str(work),profile,mode,phase])
                        probe([str(SDK),str(DLL),'compare-removed-fields',str(work),profile,mode,phase,'resaved'])
                        path=work/file;xml=xc_export(XC,path,auth,secret);tree=ET.fromstring(xml)
                        entry=next(g for g in tree.iter('Group') if g.findtext('Name')=='Nested 合成').find('Entry')
                        if len(entry.findall('History/Entry'))!=(2+int(phase)):raise RuntimeError('Independent history count differs')
                        xc_attachments(path,xml,auth,secret,work,expected_exports=2,
                                       expected_bytes={'shared.bin':bytes([0,1,255,7])})
                        snapshots.append({'phase':phase,'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'keepass_exact_all_history_fields_binaries_and_resave':'passed','keepassxc_history_and_current_attachment_bytes':'passed'})
                    batch=work/'batch-removed.kdbx'
                    xml=xc_export(XC,batch,auth,secret)
                    tree=ET.fromstring(xml)
                    entry=next(g for g in tree.iter('Group') if g.findtext('Name')=='Nested 合成').find('Entry')
                    current={item.findtext('Key'):item.findtext('Value') for item in entry.findall('String')}
                    if current.get('UserName')!='batch-user' or 'Synthetic protected' in current:
                        raise RuntimeError('Independent batch field edit differs')
                    if len(entry.findall('History/Entry'))!=6:
                        raise RuntimeError('Independent batch history count differs')
                    xc_attachments(batch,xml,auth,secret,work,expected_exports=2,
                                   expected_bytes={'shared.bin':bytes([0,1,255,7])})
                    snapshots.append({'phase':'batch','sha256':hashlib.sha256(batch.read_bytes()).hexdigest(),
                                      'keepassxc_current_fields_history_and_attachment_bytes':'passed'})
                    if (work/'input.kdbx').read_bytes()!=original:raise RuntimeError('Original source changed')
                    cases.append({'profile':profile,'credentials':mode,'source_unchanged':True,'snapshots':snapshots})
    print(json.dumps({'synthetic_only':True,'engine':engine,'case_count':len(cases),'storage_sigkill_points':faults,'cases':cases,'scope':'Formal Native/Swift protected and plain custom-field removal, exact revision, standard-field refusal, encrypted lock/recovery/save and history restoration; injected scope backend','limits':['Actual custom-field removal GUI/App Sandbox separate','SIGKILL uses this actual deletion candidate; physical power loss separate','KeePass independent resave normalizes standard-field protection defaults']}))
if __name__=='__main__':main()
