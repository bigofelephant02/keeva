#!/usr/bin/env python3
"""Synthetic movement with complete independent rich-content preservation."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import hashlib
import base64
import copy
import json
import os
import subprocess
import re
import shlex
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from verify_local_product import ROOT, checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export, xc_attachments
from verify_preservation import normalize

def main():
    engine = json.loads(checked(['python3','scripts/interop/verify_keepass_engine.py']).stdout)
    target = ROOT/LEGACY_WRITE_TARGET
    checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features',LEGACY_WRITE_FEATURE,'--release','--target-dir',str(target)])
    binary = target/'movement-smoke'
    sources = ['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/management_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(binary)])
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-movement-') as temporary:
        for kdf in ['aes','argon2d','argon2id']:
            for cipher in ['aes','chacha']:
                profile = kdf+'-'+cipher
                for mode in ['password','combo','keyfile','empty-combo']:
                    work=Path(temporary)/(profile+'-'+mode);work.mkdir()
                    (work/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK),str(DLL),'create-fields',str(work),profile,mode])
                    original=(work/'input.kdbx').read_bytes()
                    secret,auth,_=authentication(mode,work)
                    before=xc_export(XC,work/'input.kdbx',auth,secret)
                    source_meta = ET.fromstring(before).find('Meta/MemoryProtection')
                    if any(source_meta.findtext(tag) != 'True' for tag in ['ProtectUserName','ProtectURL','ProtectNotes']): raise RuntimeError('Synthetic wire protection defaults not configured')
                    before_pool=xc_attachments(work/'input.kdbx',before,auth,secret,work)
                    result=checked([str(binary),str(work),mode,'movement'])
                    if not result.stdout.startswith(b'PASS: formal group/create/rename'): raise RuntimeError('Unexpected management result')
                    result = subprocess.run([str(SDK),str(DLL),'compare-movement',str(work),profile,mode], capture_output=True, cwd=ROOT, timeout=60)
                    if result.returncode:
                        safe = re.fullmatch(rb'(?:Management comparison failed: [A-Za-z/]+\n)?MANAGEMENT_FAILURE_([0-9]+)\n', result.stderr)
                        raise RuntimeError('Management comparator code ' + safe.group(1).decode() if safe else 'Management comparator failed without safe category')
                    checked([str(SDK),str(DLL),'resave',str(work),profile,mode])
                    checked([str(SDK),str(DLL),'compare-movement-resaved',str(work),profile,mode])
                    after=xc_export(XC,work/'rust.kdbx',auth,secret)
                    after_pool=xc_attachments(work/'rust.kdbx',after,auth,secret,work)
                    xml=ET.fromstring(after);root=xml.find('Root/Group')
                    added=[g for g in root.iter('Group') if g.findtext('Name')=='SYNTHETIC_RENAMED_GROUP']
                    if len(added)!=1 or len(added[0].findall('Entry'))!=2: raise RuntimeError('Moved structure missing')
                    before_xml=ET.fromstring(before)
                    old_entries=[(g,e) for g in before_xml.iter('Group') for e in g.findall('Entry')]
                    original_parent, original_entry=min(old_entries, key=lambda pair: base64.b64decode(pair[1].findtext('UUID')))
                    uuid=original_entry.findtext('UUID')
                    moved=next(e for e in added[0].findall('Entry') if e.findtext('UUID')==uuid)
                    if moved.findtext('PreviousParentGroup')!=original_parent.findtext('UUID'): raise RuntimeError('Moved entry previous parent differs')
                    # Reverse exactly the expected structural/clock changes for
                    # independent XC comparison of every original semantic value.
                    added[0].remove(moved)
                    for target_node, old_node, tag in [(moved,original_entry,'PreviousParentGroup'),(moved.find('Times'),original_entry.find('Times'),'LocationChanged')]:
                        current=target_node.find(tag)
                        if current is not None: target_node.remove(current)
                        old=old_node.find(tag)
                        if old is not None: target_node.append(copy.deepcopy(old))
                    parent=next(g for g in root.iter('Group') if g.findtext('UUID')==original_parent.findtext('UUID'))
                    parent.append(moved)
                    owner=next(g for g in root.iter('Group') if added[0] in list(g))
                    owner.remove(added[0])
                    if normalize(before,before_pool)!=normalize(ET.tostring(xml),after_pool): raise RuntimeError('Original movement semantics changed')
                    if (work/'input.kdbx').read_bytes()!=original: raise RuntimeError('Original source changed')
                    cases.append({'profile':profile,'credentials':mode,'source_sha256':hashlib.sha256(original).hexdigest(),'saved_sha256':hashlib.sha256((work/'rust.kdbx').read_bytes()).hexdigest(),'entry_group_move_recover_save':'passed','keepass_preservation_protection_history_and_resave':'passed','keepassxc_existing_semantics_and_attachments':'passed','source_unchanged':True})
    print(json.dumps({'synthetic_only':True,'engine':engine,'cases':cases,'case_count':len(cases),'main_abi':6,'local_abi':1,'scope':'Formal Native and production Swift movement, real encrypted draft restore/save; no GUI or sandbox proof','limits':['Deletion and recycle operations not included','No additional transaction kill points; existing formal transaction evidence retained','Actual main app GUI and sandbox acceptance pending','KeePass independent resave resets standard-field protection defaults; checked explicitly, not claimed byte-identical protection after external policy normalization']}))
if __name__=='__main__':main()
