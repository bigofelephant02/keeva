#!/usr/bin/env python3
"""All16 credential transitions across six rich synthetic4.1 algorithm profiles."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import argparse,hashlib,json,os,re,shlex,subprocess,tempfile
from pathlib import Path
from verify_local_product import ROOT,checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
from verify_keepass_preservation import SDK,DLL,XC,authentication,xc_export,xc_attachments
from verify_recycle import native_build_record

def probe(args):
    result=subprocess.run(args,cwd=ROOT,capture_output=True,timeout=120)
    if result.returncode:
        safe=[line for line in result.stderr.decode(errors='replace').splitlines() if re.fullmatch(r'CREDENTIALS_(?:INVARIANT|CORE)_[0-9]+|MANAGEMENT_FAILURE_[0-9]+|Credentials comparison failed: [A-Za-z/]+',line)]
        raise RuntimeError('Synthetic credential verification failed: '+'; '.join(safe))
    return result

PROFILES = [kdf + '-' + cipher for kdf in ['aes', 'argon2d', 'argon2id'] for cipher in ['aes', 'chacha']]
MODES = ['password', 'combo', 'keyfile', 'empty-combo']


def options(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', action='append', choices=PROFILES, help='explicit profile subset; default all six')
    parser.add_argument('--credentials-old', action='append', choices=MODES, help='explicit old credential subset; default all four')
    parser.add_argument('--credentials-new', action='append', choices=MODES, help='explicit new credential subset; default all four')
    parser.add_argument('--reuse-native-build', action='store_true', help='reuse the externally verified current-source legacy-write-harness archive; still compile current Swift harness')
    parser.add_argument('--native-archive-sha256', help='required with --reuse-native-build: hash from the verified current-source build record')
    args = parser.parse_args(arguments)
    if args.reuse_native_build and not re.fullmatch(r'[0-9a-fA-F]{64}', args.native_archive_sha256 or ''):
        parser.error('--reuse-native-build requires --native-archive-sha256 from the verified build record')
    if args.native_archive_sha256 is not None and not args.reuse_native_build:
        parser.error('--native-archive-sha256 is only valid with --reuse-native-build')
    return args


def planned_cases(args):
    return [(profile, old, new)
            for profile in dict.fromkeys(args.profile or PROFILES)
            for old in dict.fromkeys(args.credentials_old or MODES)
            for new in dict.fromkeys(args.credentials_new or MODES)]


def main():
    args = options()
    engine=json.loads(checked(['python3','scripts/interop/verify_keepass_engine.py']).stdout)
    target=ROOT/LEGACY_WRITE_TARGET
    if not args.reuse_native_build:
        checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features',LEGACY_WRITE_FEATURE,'--release','--target-dir',str(target)])
    archive = target/'release/libvault_native.a'
    native_build = native_build_record(archive, args.native_archive_sha256 if args.reuse_native_build else None)
    binary=target/'credentials-smoke'
    sources=['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/credentials_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(archive),'-o',str(binary)])
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-credentials-') as temporary:
        for profile,old,new in planned_cases(args):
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
    print(json.dumps({'synthetic_only':True,'engine':engine,'native_build':native_build,'case_count':len(cases),'snapshot_count':sum(len(case['snapshots']) for case in cases),'cases':cases,'scope':'Formal Native/production Swift selected credential transitions; durable new-key recovery over old-key original, stale/empty refusal, continued edit/save, key reversion and recovery','limits':['Only selected profiles and modes were executed; this is not the original 96-case matrix unless all are selected','Actual credential GUI/App Sandbox separate','Existing encrypted recovery and byte-transaction fault evidence reused','KeePass independent resave normalizes standard-field protection defaults']}))
if __name__=='__main__':main()
