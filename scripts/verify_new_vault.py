#!/usr/bin/env python3
"""Create real-cost KDBX4.1 through formal Native/Swift; independent empty and
continued-management validation. Only newly marker-created synthetic workspaces.
"""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import hashlib
import json
import os
import shlex
import tempfile
import subprocess
import re
from pathlib import Path
from verify_local_product import ROOT, checked
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent / 'interop',) if str(x) not in _s.path]  # l2-path-bootstrap
from verify_keepassxc import checked as checked_secret
from verify_keepass_preservation import SDK, DLL, XC, authentication, xc_export
import xml.etree.ElementTree as ET

def independent_compare(args):
    result = subprocess.run(args, cwd=ROOT, capture_output=True, timeout=120)
    if result.returncode:
        # Owned probe diagnostics contain only numeric invariants or XML names.
        safe = [line for line in result.stderr.decode(errors='replace').splitlines()
                if re.fullmatch(r'MANAGEMENT_FAILURE_[0-9]+|Management comparison failed: [A-Za-z0-9_/# :.-]+', line)]
        raise RuntimeError('New-vault independent comparison failed: ' + '; '.join(safe))
    return result

def main():
    engine=json.loads(checked(['python3','scripts/interop/verify_keepass_engine.py']).stdout)
    cargo=shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS',''))
    target=ROOT/LEGACY_WRITE_TARGET
    checked(['cargo','build',*cargo,'--locked','-p','vault_native','--features',LEGACY_WRITE_FEATURE,'--release','--target-dir',str(target)])
    checked(['cargo','build',*cargo,'--locked','-p','vault_storage','-p','vault_kdbx','--features','vault_storage/dev-fixtures,vault_storage/authorized-storage,vault_kdbx/dev-fixtures','--examples','--release'])
    sources=[str(ROOT/'native/apple'/s) for s in ['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']]
    sources.append(str(ROOT/'foundation/harness/legacy_new_vault_request.swift'))
    for name,harness in [('new-vault-smoke','new_vault_smoke.swift'),('management-smoke','management_smoke.swift')]:
        checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*sources,str(ROOT/'foundation/harness'/harness),'-I',str(ROOT/'crates/vault_native/include'),str(target/'release/libvault_native.a'),'-o',str(target/name)])
    cases=[];faults=0
    with tempfile.TemporaryDirectory(prefix='keeplune-new-vault-') as temporary:
        for mode in ['password','combo','keyfile','empty-combo']:
            work=Path(temporary)/mode;work.mkdir();(work/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
            if mode!='password': (work/'synthetic.keyx').write_bytes(bytes([7])*32)
            checked([str(target/'new-vault-smoke'),str(work),mode])
            original=(work/'input.kdbx').read_bytes()
            checked([str(SDK),str(DLL),'inspect-new',str(work),'argon2id-aes',mode])
            secret,auth,core=authentication(mode,work)
            xml=ET.fromstring(xc_export(XC,work/'input.kdbx',auth,secret))
            if (xml.findtext('Meta/DatabaseName')!='SYNTHETIC_NEW_VAULT'
                or xml.findtext('Meta/HistoryMaxItems')!='10'
                or xml.findtext('Meta/HistoryMaxSize')!=str(6 * 1024 * 1024)
                or xml.findall('.//Entry')): raise RuntimeError('Independent empty new vault differs')
            checked_secret([str(ROOT/'target/release/examples/check_synthetic_fixture'),str(work/'input.kdbx'),'0',*core],secret=secret)
            checked([str(target/'management-smoke'),str(work),mode])
            independent_compare([str(SDK),str(DLL),'compare-new-management',str(work),'argon2id-aes',mode])
            checked([str(SDK),str(DLL),'resave',str(work),'argon2id-aes',mode])
            independent_compare([str(SDK),str(DLL),'compare-new-management-resaved',str(work),'argon2id-aes',mode])
            after=ET.fromstring(xc_export(XC,work/'rust.kdbx',auth,secret))
            if len(after.findall('.//Entry'))!=1 or after.findtext('Root/Group/Group/Name')!='SYNTHETIC_RENAMED_GROUP': raise RuntimeError('Independent new-vault management differs')
            if mode=='password':
                checked([str(ROOT/'target/release/examples/storage_fault_harness'),str(work/'input.kdbx'),str(work/'rust.kdbx')],timeout=180)
                faults=48
            if (work/'input.kdbx').read_bytes()!=original: raise RuntimeError('New source changed during continued copy validation')
            cases.append({'credentials':mode,'source_sha256':hashlib.sha256(original).hexdigest(),'empty_real_cost_new_vault':'passed','official_keepass_argon2id_64m_3_2_parameters':'passed','continued_groups_entries_recovery_save_independent_resave':'passed','keepassxc_empty_and_continued_management':'passed','native_cancel_lock_and_no_overwrite':'passed'})
    print(json.dumps({'synthetic_only':True,'engine':engine,'case_count':len(cases),'cases':cases,'storage_sigkill_points':faults,'scope':'Production new-vault Core/Native/Swift, actual production KDF and independent clients; injected scope backend, no GUI or actual sandbox proof','limits':['SIGKILL points cover existing byte transactions, not Native pending-request persistence','Actual GUI/sandbox and physical power-loss acceptance separate']}))
if __name__=='__main__':main()
