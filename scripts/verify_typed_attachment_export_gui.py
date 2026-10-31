#!/usr/bin/env python3
"""Fixed synthetic GUI attachment disclosure; never opens or drives the app."""
import argparse
import datetime
import json
from pathlib import Path
import xml.etree.ElementTree as ET
import verify_vault_settings_gui as base
from verify_keepass_preservation import XC, xc_export
from verify_typed_master_password import digest, safe_file
from verify_history_gui import current_bytes, SECRET
ROOT=base.ROOT
WORK=ROOT/'target/ui-acceptance/typed-attachment-export58'
MARKER=b'KEEPLUNE_SYNTHETIC_TYPED_ATTACHMENT_EXPORT_V1\n'
FLAGS=['ordinary_unlock','attachment_list_opened','output_file_and_directory_selected',
       'typed_export_success_observed','no_vault_write_authorization_requested',
       'normal_lock_and_cold_reopen','original_ciphertext_unchanged']

def validate():
    base.no_links(WORK);base.no_links(base.SOURCE)
    if safe_file(WORK,'.marker').read_bytes()!=MARKER or safe_file(WORK,'.keeplune-interop-fixture').read_bytes()!=base.CASE_MARKER:
        raise RuntimeError('Fixed synthetic export markers required')
    if digest(safe_file(WORK,'input.kdbx'))!=base.SOURCE_SHA or digest(base.SOURCE)!=base.SOURCE_SHA:
        raise RuntimeError('Immutable synthetic rich baseline changed')

def prepare():
    if WORK.exists() and any(WORK.iterdir()):validate();return {'prepared':str(WORK/'working.kdbx'),'existing':True}
    base.no_links(WORK);base.no_links(base.SOURCE)
    if digest(base.SOURCE)!=base.SOURCE_SHA:raise RuntimeError('Pinned synthetic input differs')
    WORK.mkdir(parents=True,mode=0o700,exist_ok=True)
    for name,value in [('.marker',MARKER),('.keeplune-interop-fixture',base.CASE_MARKER)]:
        with (WORK/name).open('xb') as f:f.write(value)
    base.copy_new(base.SOURCE,WORK/'input.kdbx');base.copy_new(base.SOURCE,WORK/'working.kdbx')
    xml=xc_export(XC,base.SOURCE,[],SECRET);expected,_=current_bytes(base.SOURCE,xml)
    if 'shared.bin' not in expected:raise RuntimeError('Synthetic export attachment absent')
    state={'synthetic_only':True,'source_sha256':base.SOURCE_SHA,'source_counts':base.counts(ET.fromstring(xml)),
           'gui':dict.fromkeys(FLAGS,False),'attachment_name':'shared.bin',
           'prepared_at_utc':datetime.datetime.now(datetime.timezone.utc).isoformat()}
    with (WORK/'state.json').open('x') as f:json.dump(state,f,indent=2);f.write('\n')
    return {'prepared':str(WORK/'working.kdbx'),'existing':False}

def verify():
    validate();state=json.loads(safe_file(WORK,'state.json').read_text())
    if (WORK/'verification.json').exists():raise RuntimeError('Completed evidence cannot be overwritten')
    if set(state['gui'])!=set(FLAGS) or any(v is not True for v in state['gui'].values()):raise RuntimeError('Actual GUI observations incomplete')
    if digest(safe_file(WORK,'working.kdbx'))!=base.SOURCE_SHA:raise RuntimeError('Export or cold reopen changed the original')
    source_xml=xc_export(XC,base.SOURCE,[],SECRET);expected,count=current_bytes(base.SOURCE,source_xml)
    actual=safe_file(WORK,'exported-shared.bin')
    if actual.read_bytes()!=expected[state['attachment_name']] or actual.stat().st_mode&0o777!=0o600:
        raise RuntimeError('Exported bytes or private file mode differ')
    working_xml=xc_export(XC,WORK/'working.kdbx',[],SECRET)
    if base.counts(ET.fromstring(working_xml))!=state['source_counts']:raise RuntimeError('Rich source structure changed')
    receipt={'synthetic_only':True,'source_sha256':base.SOURCE_SHA,'original_exact_cipher_unchanged':True,
             'independent_client':'KeePassXC CLI','attachment_name':state['attachment_name'],
             'exported_bytes_match_independent_client':True,'exported_sha256':digest(actual),
             'exported_length':actual.stat().st_size,'private_mode':'0600','rich_current_attachment_count':count,
             'source_structure_unchanged':True,'gui_observations':state['gui'],
             'limitations':['Readonly C sessions and all publication faults use deterministic Rust and Swift capability tests.',
                            'This does not claim a new KDBX write interoperability matrix or full VoiceOver acceptance.']}
    with (WORK/'verification.json').open('x') as f:json.dump(receipt,f,indent=2);f.write('\n')
    return receipt

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('operation',choices=['prepare','verify']);args=parser.parse_args()
    result=prepare() if args.operation=='prepare' else verify()
    print(json.dumps({'synthetic_only':True,'operation':args.operation,'passed':True,'prepared':result.get('prepared'),
                      'exported_bytes_match_independent_client':result.get('exported_bytes_match_independent_client')}))
