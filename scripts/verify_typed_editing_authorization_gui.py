#!/usr/bin/env python3
"""Fixed synthetic grant reauthorization GUI evidence; independent comparison, never drives GUI."""
import argparse
import datetime
import json
import re
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import verify_vault_settings_gui as base
from verify_keepass_preservation import SDK, DLL, XC, xc_export, xc_attachments
from verify_typed_master_password import digest, engine_record, safe_file
from verify_history_gui import current_bytes, entry_histories, SECRET
from verify_preservation import algorithm_parameters
ROOT=base.ROOT
WORK=ROOT/'target/ui-acceptance/typed-editing-authorization60'
MARKER=b'KEEPLUNE_SYNTHETIC_TYPED_EDITING_AUTHORIZATION_V1\n'
FLAGS=['ordinary_unlock_succeeded','initial_typed_authorization_succeeded','initial_name_saved',
       'candidate_accepted_save_blocked','grant_revoked','explicit_reauthorization_succeeded',
       'fixed_revision_retry_saved','cold_reopen_confirmed']

def command(operation,*extra):
    result=subprocess.run([str(SDK),str(DLL),operation,str(WORK),'aes-aes','password',*extra],cwd=ROOT,capture_output=True,timeout=90)
    with (WORK/'independent.log').open('ab') as log:
        log.write((operation+'\n').encode()); log.write(result.stdout+result.stderr)
    if result.returncode: raise RuntimeError('Independent typed editing authorization comparison failed; scoped log retained')

def validate_scope():
    base.no_links(WORK)
    if safe_file(WORK,'.marker').read_bytes()!=MARKER or safe_file(WORK,'.keeplune-interop-fixture').read_bytes()!=base.CASE_MARKER:
        raise RuntimeError('Fixed synthetic authorization markers required')
    if digest(safe_file(WORK,'input.kdbx'))!=base.SOURCE_SHA or digest(base.SOURCE)!=base.SOURCE_SHA:
        raise RuntimeError('Immutable pinned rich baseline changed')

def prepare():
    base.no_links(WORK);base.no_links(base.SOURCE)
    if digest(base.SOURCE)!=base.SOURCE_SHA: raise RuntimeError('Pinned rich synthetic source differs')
    if WORK.exists() and any(WORK.iterdir()):
        validate_scope()
        if not (WORK/'state.json').exists(): raise RuntimeError('Existing evidence has no state; refusing overwrite')
        return {'prepared':str(WORK/'working.kdbx'),'existing':True}
    WORK.mkdir(parents=True,mode=0o700,exist_ok=True)
    for name,data in [('.marker',MARKER),('.keeplune-interop-fixture',base.CASE_MARKER)]:
        with (WORK/name).open('xb') as output: output.write(data)
    base.copy_new(base.SOURCE,WORK/'input.kdbx');base.copy_new(base.SOURCE,WORK/'working.kdbx')
    tree=ET.fromstring(xc_export(XC,base.SOURCE,[],SECRET))
    state={'synthetic_only':True,'source_sha256':base.SOURCE_SHA,'engine':engine_record(),
           'source_counts':base.counts(tree),'gui':dict.fromkeys(FLAGS,False),
           'normalizer_changed':False,'prepared_at_utc':datetime.datetime.now(datetime.timezone.utc).isoformat()}
    with (WORK/'state.json').open('x') as output: json.dump(state,output,indent=2);output.write('\n')
    return {'prepared':str(WORK/'working.kdbx'),'existing':False}

def verify():
    validate_scope()
    state=json.loads(safe_file(WORK,'state.json').read_text())
    if state['engine']!=engine_record() or (WORK/'verification.json').exists(): raise RuntimeError('Engine changed or completed receipt exists')
    if set(state['gui'])!=set(FLAGS) or any(v is not True for v in state['gui'].values()):
        raise RuntimeError('Required independent GUI observations incomplete')
    original=safe_file(WORK,'input.kdbx')
    initial=safe_file(WORK,'initial-saved.kdbx')
    blocked=safe_file(WORK,'blocked-before-reauthorize.kdbx')
    if digest(initial)==base.SOURCE_SHA or digest(blocked)!=digest(initial):
        raise RuntimeError('Initial save or refused-candidate ciphertext capture differs')
    protection=WORK/'protection';base.no_links(protection)
    captures=list(protection.iterdir())
    if any(not p.is_file() or p.is_symlink() for p in captures):raise RuntimeError('Regular protection snapshots only')
    protected_original=[p for p in captures if re.fullmatch(r'keeplune-backup-[0-9a-f]{16}-[0-9]+-a-[0-9]+\.kdbx',p.name) and digest(p)==base.SOURCE_SHA]
    if len(protected_original)!=1:raise RuntimeError('Exact original daily automatic snapshot required')
    if digest(safe_file(WORK,'working.kdbx'))!=digest(safe_file(WORK,'saved.kdbx')):
        raise RuntimeError('Working file differs from captured authorized save')
    command('compare-typed-editing-authorization-initial');
    command('compare-typed-editing-authorization');command('resave-typed-editing-authorization');command('compare-typed-editing-authorization','resaved')
    before=xc_export(XC,base.SOURCE,[],SECRET);tree=ET.fromstring(before)
    expected_bytes,count=current_bytes(base.SOURCE,before);histories=entry_histories(tree)
    source_header,source_kdf=algorithm_parameters(base.SOURCE.read_bytes());snapshots=[]
    for name in ['saved.kdbx','independent-saved.kdbx']:
        path=safe_file(WORK,name);header,kdf=algorithm_parameters(path.read_bytes())
        if header[2]!=source_header[2] or header[3]!=source_header[3] or {k:v for k,v in kdf.items() if k!=b'S'}!={k:v for k,v in source_kdf.items() if k!=b'S'}:
            raise RuntimeError('Cipher/compression/KDF parameters changed')
        xml=xc_export(XC,path,[],SECRET);actual=ET.fromstring(xml)
        if actual.findtext('Meta/DatabaseName')!='Reauthorized Synthetic' or base.counts(actual)!=state['source_counts'] or entry_histories(actual)!=histories:
            raise RuntimeError('Authorized name or historical/current payload counts differ')
        with tempfile.TemporaryDirectory(prefix='keeplune-authorization59-attachments-') as temporary:
            xc_attachments(path,xml,[],SECRET,Path(temporary),expected_exports=count,expected_bytes=expected_bytes)
        snapshots.append({'file':name,'sha256':digest(path),'complete_canonical':'passed','xc_attachment_bytes':'passed',
                          'all_history_and_metadata':'passed','cipher_compression_kdf':'passed'})
    receipt={'synthetic_only':True,'engine':state['engine'],'source_sha256':base.SOURCE_SHA,'normalizer_changed':False,
             'failed_candidate_did_not_overwrite':True,'initial_saved_sha256':digest(initial),
             'daily_original_snapshot':{'file':str(protected_original[0].relative_to(WORK)),'sha256':digest(protected_original[0])},'snapshots':snapshots,'snapshot_count':len(snapshots),
             'gui_observations':state['gui'],'limitations':['GUI observations are separate from independent semantic comparison.']}
    with (WORK/'verification.json').open('x') as output: json.dump(receipt,output,indent=2);output.write('\n')
    return receipt

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('operation',choices=['prepare','verify']);args=parser.parse_args()
    result=prepare() if args.operation=='prepare' else verify()
    print(json.dumps({'synthetic_only':True,'operation':args.operation,'passed':True,'prepared':result.get('prepared'),'snapshot_count':result.get('snapshot_count')}))
