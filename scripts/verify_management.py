#!/usr/bin/env python3
"""Synthetic formal management Native/Swift -> independent full preservation."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import hashlib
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
    binary = target/'management-smoke'
    sources = ['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/management_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(binary)])
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-management-') as temporary:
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
                    result=checked([str(binary),str(work),mode])
                    if not result.stdout.startswith(b'PASS: formal group/create/rename'): raise RuntimeError('Unexpected management result')
                    result = subprocess.run([str(SDK),str(DLL),'compare-management',str(work),profile,mode], capture_output=True, cwd=ROOT, timeout=60)
                    if result.returncode:
                        safe = re.fullmatch(rb'(?:Management comparison failed: [A-Za-z/]+\n)?MANAGEMENT_FAILURE_([0-9]+)\n', result.stderr)
                        raise RuntimeError('Management comparator code ' + safe.group(1).decode() if safe else 'Management comparator failed without safe category')
                    checked([str(SDK),str(DLL),'resave',str(work),profile,mode])
                    checked([str(SDK),str(DLL),'compare-management-resaved',str(work),profile,mode])
                    after=xc_export(XC,work/'rust.kdbx',auth,secret)
                    after_pool=xc_attachments(work/'rust.kdbx',after,auth,secret,work)
                    xml=ET.fromstring(after);root=xml.find('Root/Group')
                    added=[g for g in root.findall('Group') if g.findtext('Name')=='SYNTHETIC_RENAMED_GROUP']
                    if len(added)!=1 or len(added[0].findall('Entry'))!=1: raise RuntimeError('Created structure missing')
                    if 'synthetic-new-tag' not in (added[0].find('Entry').findtext('Tags') or '').split(','):
                        raise RuntimeError('Created entry tags missing in independent client')
                    root.remove(added[0])
                    if normalize(before,before_pool)!=normalize(ET.tostring(xml),after_pool): raise RuntimeError('Original semantics changed')
                    if (work/'input.kdbx').read_bytes()!=original: raise RuntimeError('Original source changed')
                    cases.append({'profile':profile,'credentials':mode,'source_sha256':hashlib.sha256(original).hexdigest(),'saved_sha256':hashlib.sha256((work/'rust.kdbx').read_bytes()).hexdigest(),'group_create_rename_entry_create_recover_save':'passed','keepass_preservation_protection_history_and_resave':'passed','keepassxc_existing_semantics_and_attachments':'passed','source_unchanged':True})
    print(json.dumps({'synthetic_only':True,'engine':engine,'cases':cases,'case_count':len(cases),'main_abi':6,'local_abi':1,'scope':'Formal Native and production Swift creation/group projections, real encrypted draft restore/save; no GUI or sandbox proof','limits':['No entry/group deletion, movement or recycle operations yet','No additional transaction kill points; existing formal transaction evidence retained','Actual main app GUI and sandbox acceptance pending','KeePass independent resave resets standard-field protection defaults; checked explicitly, not claimed byte-identical protection after external policy normalization']}))
if __name__=='__main__':main()
