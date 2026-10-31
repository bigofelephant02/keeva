#!/usr/bin/env python3
"""Fixed synthetic verified-backup GUI restore evidence; no GUI or product builds."""
import argparse
import datetime
import json
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import verify_vault_settings_gui as base
from verify_keepass_preservation import SDK,DLL,XC,xc_export,xc_attachments
from verify_typed_master_password import digest,engine_record,safe_file
from verify_history_gui import current_bytes,entry_histories,SECRET
from verify_preservation import algorithm_parameters
ROOT=base.ROOT
WORK=ROOT/'target/ui-acceptance/typed-backup-restore56'
MARKER=b'KEEPLUNE_SYNTHETIC_TYPED_BACKUP_RESTORE_V1\n'
FLAGS=['original_backup_created','edited_vault_saved','backup_verified','restore_confirmed',
       'typed_restore_completed','restored_vault_reopened','restored_contents_observed']

def command(operation,*extra):
    result=subprocess.run([str(SDK),str(DLL),operation,str(WORK),'aes-aes','password',*extra],cwd=ROOT,capture_output=True,timeout=90)
    with (WORK/'independent.log').open('ab') as log:log.write((operation+'\n').encode());log.write(result.stdout+result.stderr)
    if result.returncode:raise RuntimeError('Independent verified-backup comparison failed; scoped log retained')

def validate_scope():
    base.no_links(WORK)
    if safe_file(WORK,'.marker').read_bytes()!=MARKER or safe_file(WORK,'.keeplune-interop-fixture').read_bytes()!=base.CASE_MARKER:
        raise RuntimeError('Fixed synthetic backup restoration markers required')
    if digest(safe_file(WORK,'input.kdbx'))!=base.SOURCE_SHA or digest(base.SOURCE)!=base.SOURCE_SHA:
        raise RuntimeError('Immutable pinned rich baseline changed')

def prepare():
    base.no_links(WORK);base.no_links(base.SOURCE)
    if digest(base.SOURCE)!=base.SOURCE_SHA:raise RuntimeError('Pinned rich input differs')
    if WORK.exists() and any(WORK.iterdir()):
        validate_scope()
        if not (WORK/'state.json').exists():raise RuntimeError('Existing evidence has no state; refusing overwrite')
        return {'prepared':str(WORK/'working.kdbx'),'existing':True}
    WORK.mkdir(parents=True,mode=0o700,exist_ok=True)
    for name,value in [('.marker',MARKER),('.keeplune-interop-fixture',base.CASE_MARKER)]:
        with (WORK/name).open('xb') as output:output.write(value)
    base.copy_new(base.SOURCE,WORK/'input.kdbx');base.copy_new(base.SOURCE,WORK/'working.kdbx')
    tree=ET.fromstring(xc_export(XC,base.SOURCE,[],SECRET))
    state={'synthetic_only':True,'source_sha256':base.SOURCE_SHA,'source_counts':base.counts(tree),
           'engine':engine_record(),'normalizer_changed':False,'gui':dict.fromkeys(FLAGS,False),
           'prepared_at_utc':datetime.datetime.now(datetime.timezone.utc).isoformat()}
    with (WORK/'state.json').open('x') as output:json.dump(state,output,indent=2);output.write('\n')
    return {'prepared':str(WORK/'working.kdbx'),'existing':False}

def verify():
    validate_scope();state=json.loads(safe_file(WORK,'state.json').read_text())
    if state['engine']!=engine_record() or (WORK/'verification.json').exists():raise RuntimeError('Engine changed or completed receipt exists')
    if set(state['gui'])!=set(FLAGS) or any(v is not True for v in state['gui'].values()):raise RuntimeError('Actual GUI observations incomplete')
    saved=safe_file(WORK,'saved.kdbx');edited=safe_file(WORK,'edited-before-restore.kdbx')
    if digest(saved)!=base.SOURCE_SHA or digest(safe_file(WORK,'working.kdbx'))!=base.SOURCE_SHA:
        raise RuntimeError('Restored original is not the exact selected baseline ciphertext')
    edited_sha=digest(edited)
    if edited_sha==base.SOURCE_SHA:raise RuntimeError('No distinct pre-restoration edited ciphertext observed')
    protection=WORK/'protection';base.no_links(protection)
    files=list(protection.iterdir())
    if any(p.is_symlink() or not p.is_file() for p in files):raise RuntimeError('Protection must contain only regular captured snapshot files')
    matches=[p for p in files if re.fullmatch(r'keeplune-backup-[0-9a-f]{16}-[0-9]+-h-[0-9]+\.kdbx',p.name) and digest(p)==edited_sha]
    if len(matches)!=1:raise RuntimeError('Exactly one named high-risk protection point must match pre-restore ciphertext')
    command('compare-typed-backup-restore');command('resave-typed-backup-restore');command('compare-typed-backup-restore','resaved')
    before=xc_export(XC,base.SOURCE,[],SECRET);tree=ET.fromstring(before);histories=entry_histories(tree)
    expected_bytes,count=current_bytes(base.SOURCE,before);source_header,source_kdf=algorithm_parameters(base.SOURCE.read_bytes());snapshots=[]
    for name in ['saved.kdbx','independent-saved.kdbx']:
        path=safe_file(WORK,name);header,kdf=algorithm_parameters(path.read_bytes())
        if header[2]!=source_header[2] or header[3]!=source_header[3] or {k:v for k,v in kdf.items() if k!=b'S'}!={k:v for k,v in source_kdf.items() if k!=b'S'}:
            raise RuntimeError('Cipher/compression/KDF parameters changed')
        xml=xc_export(XC,path,[],SECRET);actual=ET.fromstring(xml)
        if base.counts(actual)!=state['source_counts'] or entry_histories(actual)!=histories:raise RuntimeError('Historical/current payload or metadata counts changed')
        with tempfile.TemporaryDirectory(prefix='keeplune-backup-restore56-attachments-') as temporary:
            xc_attachments(path,xml,[],SECRET,Path(temporary),expected_exports=count,expected_bytes=expected_bytes)
        snapshots.append({'file':name,'sha256':digest(path),'complete_canonical':'passed','xc_attachment_bytes':'passed','all_history_and_metadata':'passed','cipher_compression_kdf':'passed'})
    receipt={'synthetic_only':True,'engine':state['engine'],'normalizer_changed':False,'source_sha256':base.SOURCE_SHA,
             'restored_exact_selected_ciphertext':True,'pre_restore_sha256':edited_sha,
             'exact_high_risk_protection':{'file':str(matches[0].relative_to(WORK)),'sha256':digest(matches[0])},
             'snapshots':snapshots,'snapshot_count':len(snapshots),'gui_observations':state['gui']}
    with (WORK/'verification.json').open('x') as output:json.dump(receipt,output,indent=2);output.write('\n')
    return receipt

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('operation',choices=['prepare','verify']);args=parser.parse_args()
    result=prepare() if args.operation=='prepare' else verify()
    print(json.dumps({'synthetic_only':True,'operation':args.operation,'passed':True,'prepared':result.get('prepared'),'snapshot_count':result.get('snapshot_count')}))
