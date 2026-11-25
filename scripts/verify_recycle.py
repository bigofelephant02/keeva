#!/usr/bin/env python3
"""Formal recycle snapshots, synthetic rich 4.1 only; no user app or vaults."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS, LEGACY_WRITE_TARGET, LEGACY_WRITE_FEATURE
import argparse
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

def sha256_file(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def native_source_observation(archive):
    paths = {ROOT / 'Cargo.toml', ROOT / 'Cargo.lock', ROOT / 'vendor/keepass/Cargo.toml',
             ROOT / 'crates/vault_native/include/keeplune.h'}
    paths.update((ROOT / 'crates').rglob('*.rs'))
    paths.update((ROOT / 'crates').rglob('Cargo.toml'))
    paths.update((ROOT / 'vendor/keepass/src').rglob('*.rs'))
    ordered = sorted(paths, key=lambda path: str(path.relative_to(ROOT)))
    # An externally supplied verified hash establishes the artifact identity;
    # also refuse source edits made after that artifact was built.
    if any(path.stat().st_mtime_ns > archive.stat().st_mtime_ns for path in ordered):
        raise RuntimeError('Native archive predates Rust/header inputs; rebuild before verification')
    digest = hashlib.sha256()
    for path in ordered:
        digest.update(str(path.relative_to(ROOT)).encode('utf-8') + b'\0')
        digest.update(bytes.fromhex(sha256_file(path)))
    return {'files': len(ordered), 'source_sha256': digest.hexdigest(), 'source_not_newer_than_archive': True}


def native_build_record(archive, verified_hash=None):
    if not archive.is_file() or archive.stat().st_size == 0:
        raise RuntimeError('Native archive is missing; build the current legacy-write-harness archive before reuse')
    archive_hash = sha256_file(archive)
    if verified_hash is not None and archive_hash != verified_hash.lower():
        raise RuntimeError('Native archive does not match the verified build hash')
    return {'archive_sha256': archive_hash,
            'origin': 'externally_verified_hash_reuse' if verified_hash is not None else 'built_from_current_source',
            'inputs': native_source_observation(archive)}


def probe(args):
    result = subprocess.run(args, cwd=ROOT, capture_output=True, timeout=120)
    if result.returncode:
        safe = [line for line in result.stderr.decode(errors='replace').splitlines()
                if re.fullmatch(r'RECYCLE_(?:INVARIANT|CORE)_[0-9]+|MANAGEMENT_FAILURE_[0-9]+|(?:Disabled recycle|Recycle) comparison failed: [A-Za-z/]+', line)]
        raise RuntimeError('Synthetic recycle verification failed: ' + '; '.join(safe))
    return result

def disabled_policy_cases(binary, profiles, modes):
    """Formal Native candidates compared by independent KeePass and XC engines.

    The existing canonical comparator retains current/history binary bytes,
    public header values and parent references. No new ignored fields are added.
    Actual GUI backup creation and App Sandbox acceptance remain separate.
    """
    cases = []
    with tempfile.TemporaryDirectory(prefix='keeplune-disabled-policy-') as temporary:
        for profile in profiles:
            for mode in modes:
                for scenario in ['entry', 'group', 'ancestor']:
                    work = Path(temporary) / (profile + '-' + mode + '-' + scenario)
                    work.mkdir()
                    (work / '.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                    checked([str(SDK), str(DLL), 'create-disabled-policy', str(work), profile, mode, scenario])
                    original = (work / 'input.kdbx').read_bytes()
                    secret, auth, _ = authentication(mode, work)
                    before = ET.fromstring(xc_export(XC, work / 'input.kdbx', auth, secret))
                    protection = ET.tostring(before.find('Meta/MemoryProtection'))
                    recycle_id = before.findtext('Meta/RecycleBinUUID')
                    probe([str(binary), str(work), mode, scenario])
                    snapshots = []
                    for phase in [1, 2]:
                        probe([str(SDK), str(DLL), 'compare-disabled-policy', str(work), profile, mode, scenario, str(phase)])
                        probe([str(SDK), str(DLL), 'resave-disabled-policy', str(work), profile, mode, scenario, str(phase)])
                        probe([str(SDK), str(DLL), 'compare-disabled-policy', str(work), profile, mode, scenario, str(phase), 'resaved'])
                        path = work / ('disabled-' + str(phase) + '.kdbx')
                        xml = xc_export(XC, path, auth, secret)
                        tree = ET.fromstring(xml)
                        if tree.findtext('Meta/RecycleBinEnabled') != 'False' or tree.findtext('Meta/RecycleBinUUID') != recycle_id:
                            raise RuntimeError('Independent disabled recycle policy/UUID differs')
                        if ET.tostring(tree.find('Meta/MemoryProtection')) != protection:
                            raise RuntimeError('Product changed database protection defaults')
                        expected = 2 if phase == 1 or scenario == 'ancestor' else 1
                        entries = [entry for group in tree.iter('Group') for entry in group.findall('Entry')]
                        if len(entries) != expected:
                            raise RuntimeError('Independent disabled recycle entry count differs')
                        xc_attachments(path, xml, auth, secret, work, expected_exports=expected)
                        snapshots.append({'phase': phase, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
                            'keepass_exact_current_and_history_fields_bytes_parentrefs_tombstones': 'passed',
                            'keepass_independent_resave': 'passed', 'keepassxc_policy_uuid_protection_current_attachments': 'passed'})
                    if scenario == 'ancestor' and (work / 'disabled-1.kdbx').read_bytes() != (work / 'disabled-2.kdbx').read_bytes():
                        raise RuntimeError('Rejected deep recycle-ancestor deletion changed ciphertext')
                    if (work / 'input.kdbx').read_bytes() != original:
                        raise RuntimeError('Original disabled-policy fixture changed')
                    cases.append({'profile': profile, 'credentials': mode, 'scenario': scenario,
                        'source_unchanged': True, 'source_sha256': hashlib.sha256(original).hexdigest(), 'snapshots': snapshots})
    return cases


def main():
    profiles = [kdf + '-' + cipher for kdf in ['aes', 'argon2d', 'argon2id'] for cipher in ['aes', 'chacha']]
    modes = ['password', 'combo', 'keyfile', 'empty-combo']
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--disabled-policy', action='store_true', help='run explicit disabled-policy entry/group/deep-ancestor scenarios instead of the original eight-phase matrix')
    parser.add_argument('--profile', action='append', choices=profiles, help='explicit profile subset; defaults to all six')
    parser.add_argument('--credentials', action='append', choices=modes, help='explicit credential subset; defaults to all four')
    parser.add_argument('--reuse-native-build', action='store_true',
                        help='use an externally built target/legacy-local-write/release/libvault_native.a; caller must ensure it matches the source under test; still compile the current Swift harness')
    parser.add_argument('--native-archive-sha256', help='required with --reuse-native-build: hash from the externally verified current-source build record')
    args = parser.parse_args()
    if args.reuse_native_build and not re.fullmatch(r'[0-9a-fA-F]{64}', args.native_archive_sha256 or ''):
        parser.error('--reuse-native-build requires --native-archive-sha256 from the verified build record')
    if args.native_archive_sha256 is not None and not args.reuse_native_build:
        parser.error('--native-archive-sha256 is only valid with --reuse-native-build')
    selected_profiles = list(dict.fromkeys(args.profile or profiles))
    selected_modes = list(dict.fromkeys(args.credentials or modes))
    engine = json.loads(checked(['python3', 'scripts/interop/verify_keepass_engine.py']).stdout)
    target = ROOT/LEGACY_WRITE_TARGET
    archive = target/'release/libvault_native.a'
    if not args.reuse_native_build:
        checked(['cargo','build',*shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS','')),'--locked','-p','vault_native','--features',LEGACY_WRITE_FEATURE,'--release','--target-dir',str(target)])
    native_build = native_build_record(archive, args.native_archive_sha256 if args.reuse_native_build else None)
    binary = target/'recycle-smoke'
    sources = ['FileAccess.swift','WriteDirectoryAccess.swift','ReadSourceBinding.swift','LocalWriteBinding.swift','RecoveryWorkspace.swift']
    checked(['swiftc', *LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*[str(ROOT/'native/apple'/s) for s in sources],str(ROOT/'foundation/harness/recycle_smoke.swift'),'-I',str(ROOT/'crates/vault_native/include'),str(archive),'-o',str(binary)])
    if args.disabled_policy:
        cases = disabled_policy_cases(binary, selected_profiles, selected_modes)
        print(json.dumps({'synthetic_only': True, 'engine': engine, 'native_build': native_build, 'case_count': len(cases),
            'snapshot_count': sum(len(case['snapshots']) for case in cases), 'cases': cases,
            'scope': 'Formal Native policy disable, explicit active permanent deletion, >80-layer recycle ancestor refusal; independent engine current/history bytes, previous-parent references, tombstones and header values',
            'limits': ['Synthetic scoped backend; actual GUI and App Sandbox separate',
                       'Legacy C ABI harness does not validate typed mutation risk policy; see Rust vault_native typed mutation tests; actual platform snapshot creation requires GUI acceptance',
                       'No claim that selected profiles/credentials cover the complete F2 matrix']}))
        return
    cases=[]
    with tempfile.TemporaryDirectory(prefix='keeplune-recycle-') as temporary:
        for profile in selected_profiles:
            for mode in selected_modes:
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
    print(json.dumps({'synthetic_only':True,'engine':engine,'native_build':native_build,'case_count':len(cases),'snapshot_count':sum(len(c['snapshots']) for c in cases),'cases':cases,'scope':'Production Native and Swift recycle, restore, missing-parent fallback, permanent deletion and empty-bin with encrypted recovery; injected scope backend','limits':['Actual GUI and App Sandbox acceptance separate','Existing byte-transaction fault evidence reused; no new transaction algorithm','KeePass resave normalizes standard-field protection defaults; original product wire policy separately checked by XC']}))
if __name__=='__main__':main()
