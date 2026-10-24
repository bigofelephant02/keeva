#!/usr/bin/env python3
"""All16 credential transitions across six rich synthetic4.1 algorithm profiles."""
import hashlib,json,os,re,shlex,subprocess,tempfile
from pathlib import Path
from verify_local_product import ROOT,checked
from verify_keepass_preservation import SDK,DLL,XC,authentication,xc_export,xc_attachments

def probe(args):
    result=subprocess.run(args,cwd=ROOT,capture_output=True,timeout=120)
    if result.returncode:
        safe=[line for line in result.stderr.decode(errors='replace').splitlines() if re.fullmatch(r'CREDENTIALS_(?:INVARIANT|CORE)_[0-9]+|MANAGEMENT_FAILURE_[0-9]+|Credentials comparison failed: [A-Za-z/]+',line)]
        raise RuntimeError('Synthetic credential verification failed: '+'; '.join(safe))
    return result

def main():
    engine=json.loads(checked(['python3','scripts/verify_keepass_engine.py']).stdout)
    target=ROOT/'target/local-product'
    checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features','local-product','--release','--target-dir',str(target)])
    binary=target/'credentials-smoke'
    sources=['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc','-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/credentials_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(binary)])
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-credentials-') as temporary:
        for kdf in ['aes','argon2d','argon2id']:
            for cipher in ['aes','chacha']:
                profile=kdf+'-'+cipher
                for old in ['password','combo','keyfile','empty-combo']:
                    for new in ['password','combo','keyfile','empty-combo']:
                        work=Path(temporary)/(profile+'-'+old+'-'+new);work.mkdir();(work/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                        (work/'changed.keyx').write_bytes(bytes([19])*32)
                        probe([str(SDK),str(DLL),'create',str(work),profile,old])
                        original=(work/'input.kdbx').read_bytes();probe([str(binary),str(work),old,new])
                        snapshots=[]
                        for phase,file in [(1,'changed.kdbx'),(2,'edited.kdbx'),(3,'reverted.kdbx')]:
                            probe([str(SDK),str(DLL),'compare-credentials',str(work),profile,old,new,str(phase)])
                            probe([str(SDK),str(DLL),'resave-credentials',str(work),profile,old,new,str(phase)])
                            probe([str(SDK),str(DLL),'compare-credentials',str(work),profile,old,new,str(phase),'resaved'])
                            if phase==3:secret,auth,_=authentication(old,work)
                            else:
                                secret=b'\n' if new in ['keyfile','empty-combo'] else b'changed-synthetic-only\n'
                                auth=[] if new=='password' else ['-k',str(work/'changed.keyx')]
                                if new=='keyfile':auth+=['--no-password']
                            path=work/file;xml=xc_export(XC,path,auth,secret)
                            xc_attachments(path,xml,auth,secret,work)
                            snapshots.append({'phase':phase,'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'keepass_full_metadata_fields_history_binaries_and_resave':'passed','keepassxc_current_attachment_bytes':'passed'})
                        if (work/'input.kdbx').read_bytes()!=original:raise RuntimeError('Synthetic source changed')
                        cases.append({'profile':profile,'old_mode':old,'new_mode':new,'source_unchanged':True,'snapshots':snapshots})
    print(json.dumps({'synthetic_only':True,'engine':engine,'case_count':len(cases),'cases':cases,'scope':'Formal Native/production Swift all credential modes; durable new-key recovery over old-key original, stale/empty refusal, continued edit/save, key reversion and recovery','limits':['Actual credential GUI/App Sandbox separate','Existing encrypted recovery and byte-transaction fault evidence reused','KeePass independent resave normalizes standard-field protection defaults']}))
if __name__=='__main__':main()
