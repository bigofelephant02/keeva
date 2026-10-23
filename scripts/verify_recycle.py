#!/usr/bin/env python3
"""Formal recycle snapshots, synthetic rich 4.1 only; no user app or vaults."""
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
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments

def probe(args):
    result = subprocess.run(args, cwd=ROOT, capture_output=True, timeout=120)
    if result.returncode:
        safe = [line for line in result.stderr.decode(errors='replace').splitlines()
                if re.fullmatch(r'RECYCLE_(?:INVARIANT|CORE)_[0-9]+|MANAGEMENT_FAILURE_[0-9]+|Recycle comparison failed: [A-Za-z/]+', line)]
        raise RuntimeError('Synthetic recycle verification failed: ' + '; '.join(safe))
    return result

def main():
    engine = json.loads(checked(['python3', 'scripts/verify_keepass_engine.py']).stdout)
    target = ROOT/'target/local-product'
    checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features','local-product','--release','--target-dir',str(target)])
    binary = target/'recycle-smoke'
    sources = ['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc','-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/recycle_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(binary)])
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-recycle-') as temporary:
        for kdf in ['aes','argon2d','argon2id']:
            for cipher in ['aes','chacha']:
                profile=kdf+'-'+cipher
                for mode in ['password','combo','keyfile','empty-combo']:
                    work=Path(temporary)/(profile+'-'+mode);work.mkdir()
                    (work/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK),str(DLL),'create-fields',str(work),profile,mode])
                    original=(work/'input.kdbx').read_bytes()
                    secret,auth,_=authentication(mode,work)
                    before=ET.fromstring(xc_export(XC,work/'input.kdbx',auth,secret))
                    protection=ET.tostring(before.find('Meta/MemoryProtection'))
                    probe([str(binary),str(work),mode])
                    snapshots=[]
                    for phase in range(1,9):
                        probe([str(SDK),str(DLL),'compare-recycle',str(work),profile,mode,str(phase)])
                        probe([str(SDK),str(DLL),'resave-recycle',str(work),profile,mode,str(phase)])
                        probe([str(SDK),str(DLL),'compare-recycle',str(work),profile,mode,str(phase),'resaved'])
                        path=work/('recycle-'+str(phase)+'.kdbx')
                        xml=xc_export(XC,path,auth,secret)
                        tree=ET.fromstring(xml)
                        if ET.tostring(tree.find('Meta/MemoryProtection'))!=protection: raise RuntimeError('Product changed database protection defaults')
                        entries=[entry for group in tree.iter('Group') for entry in group.findall('Entry')]
                        expected=2 if phase<=6 else 1 if phase==7 else 0
                        if len(entries)!=expected: raise RuntimeError('Independent recycle entry count differs')
                        xc_attachments(path,xml,auth,secret,work,expected_exports=expected)
                        snapshots.append({'phase':phase,'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'keepass_exact_and_independent_resave':'passed','keepassxc_structure_protection_attachments':'passed'})
                    if (work/'input.kdbx').read_bytes()!=original: raise RuntimeError('Original input changed')
                    cases.append({'profile':profile,'credentials':mode,'source_unchanged':True,'snapshots':snapshots})
    print(json.dumps({'synthetic_only':True,'engine':engine,'case_count':len(cases),'snapshot_count':sum(len(c['snapshots']) for c in cases),'cases':cases,'scope':'Production Native and Swift recycle, restore, missing-parent fallback, permanent deletion and empty-bin with encrypted recovery; injected scope backend','limits':['Actual GUI and App Sandbox acceptance separate','Existing byte-transaction fault evidence reused; no new transaction algorithm','KeePass resave normalizes standard-field protection defaults; original product wire policy separately checked by XC']}))
if __name__=='__main__':main()
