#!/usr/bin/env python3
"""Synthetic KeePassXC -> Rust metadata edit -> KeePassXC full semantic comparison.

Plaintext XML remains in memory except the temporary synthetic import fixture.
Diagnostics never print field contents or full projections. This adapter probe is
not a Native/user overwrite admission or a replacement for the complete F2 gate.
"""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
import argparse
import base64
import copy
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from verify_keepassxc import ROOT, checked
from verify_preservation import PASSWORD, algorithm_parameters, attachment_pool, changed_paths, normalize, put, rich_xml


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', default='/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli')
    args = parser.parse_args()
    subprocess.run(['cargo', 'build', *shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', '')),
                    '--locked', '--release', '-p', 'vault_kdbx', '--features', 'dev-fixtures,local-write',
                    '--example', 'make_fixture', '--example', 'edit_metadata_synthetic_fixture'], cwd=ROOT, check=True)
    results = []
    with tempfile.TemporaryDirectory(prefix='keeplune-metadata-interop-') as temporary:
        work = Path(temporary)
        seed = work / 'seed.kdbx'
        checked([str(ROOT / 'target/release/examples/make_fixture'), str(seed)])
        seed_xml = checked([args.cli, 'export', str(seed)], secret=PASSWORD).stdout
        root = ET.fromstring(rich_xml(seed_xml))
        put(root.find('Meta'), 'HistoryMaxItems', '7')
        put(root.find('Meta'), 'HistoryMaxSize', '1048576')
        put(root.find('Meta'), 'RecycleBinEnabled', 'False')
        # Preserve an existing native recycle UUID and nested group structure;
        # flipping the policy must not remove or recreate that group.
        recycle_id = base64.b64encode(bytes([71]) * 16).decode()
        put(root.find('Meta'), 'RecycleBinUUID', recycle_id)
        recycle = ET.SubElement(root.find('Root/Group'), 'Group')
        put(recycle, 'UUID', recycle_id)
        put(recycle, 'Name', 'Synthetic existing recycle')
        recycle.append(copy.deepcopy(root.find('Root/Group/Times')))
        xml = work / 'synthetic.xml'
        xml.write_bytes(ET.tostring(root, encoding='utf-8', xml_declaration=True))
        for attempt in range(8):
            candidate = work / f'import-{attempt}.kdbx'
            checked([args.cli, 'import', '-p', '-t', '100', str(xml), str(candidate)], secret=PASSWORD * 2,
                    stage='synthetic metadata import')
            _, parameters = algorithm_parameters(candidate.read_bytes())
            rounds = int.from_bytes(parameters[b'R'], 'little')
            if 0 < rounds <= 20_000_000:
                source = candidate.read_bytes()
                break
        else:
            raise RuntimeError('synthetic calibration exceeded Core admission')
        for mode in ['name', 'count', 'size', 'unlimited', 'recycle-enable', 'recycle-disable']:
            case = work / mode
            case.mkdir()
            (case / '.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
            database = case / 'input.kdbx'
            database.write_bytes(source)
            if mode == 'recycle-disable':
                checked([str(ROOT / 'target/release/examples/edit_metadata_synthetic_fixture'), str(case), 'recycle-enable'],
                        stage='prepare independently readable enabled policy')
                (case / 'rust.kdbx').replace(database)
            case_source = database.read_bytes()
            before_xml = checked([args.cli, 'export', str(database)], secret=PASSWORD).stdout
            before = ET.fromstring(before_xml)
            histories = before.findall('Root//Group/Entry/History')
            if sum(len(history) for history in histories) != 2:
                raise RuntimeError('source did not preserve synthetic history')
            before_pool = attachment_pool(args.cli, database, before_xml, case)
            checked([str(ROOT / 'target/release/examples/edit_metadata_synthetic_fixture'), str(case), mode],
                    stage='Rust metadata candidate')
            output = case / 'rust.kdbx'
            after_xml = checked([args.cli, 'export', str(output)], secret=PASSWORD,
                                stage='independent metadata candidate reopen').stdout
            after = ET.fromstring(after_xml)
            after_pool = attachment_pool(args.cli, output, after_xml, case)
            expected = copy.deepcopy(before)
            if mode == 'name':
                put(expected.find('Meta'), 'DatabaseName', 'Synthetic renamed 合成')
                stamp = after.findtext('Meta/DatabaseNameChanged')
                if not stamp:
                    raise RuntimeError('name timestamp missing')
                put(expected.find('Meta'), 'DatabaseNameChanged', stamp)
            elif mode == 'count':
                put(expected.find('Meta'), 'HistoryMaxItems', '1')
                for history in expected.findall('Root//Group/Entry/History'):
                    history[:] = list(history)[-1:]
            elif mode == 'size':
                put(expected.find('Meta'), 'HistoryMaxSize', '0')
                for history in expected.findall('Root//Group/Entry/History'):
                    history[:] = []
                    history.text = None  # Empty containers have no XML indentation payload.
            elif mode == 'unlimited':
                put(expected.find('Meta'), 'HistoryMaxItems', '-1')
                put(expected.find('Meta'), 'HistoryMaxSize', '-1')
            else:
                put(expected.find('Meta'), 'RecycleBinEnabled', 'True' if mode == 'recycle-enable' else 'False')
                stamp = after.findtext('Meta/RecycleBinChanged')
                if not stamp:
                    raise RuntimeError('recycle policy timestamp missing')
                put(expected.find('Meta'), 'RecycleBinChanged', stamp)
            stamp = after.findtext('Meta/SettingsChanged')
            if not stamp:
                raise RuntimeError('settings timestamp missing')
            put(expected.find('Meta'), 'SettingsChanged', stamp)
            if normalize(ET.tostring(expected), before_pool) != normalize(after_xml, after_pool):
                raise RuntimeError('unexpected semantic paths in ' + mode + ': ' + ', '.join(changed_paths(normalize(ET.tostring(expected), before_pool), normalize(after_xml, after_pool))))
            if database.read_bytes() != case_source:
                raise RuntimeError('synthetic source changed')
            results.append({'case': mode, 'independent_reopen': True, 'full_semantic_comparison': True,
                            'source_unchanged': True, 'source_sha256': hashlib.sha256(case_source).hexdigest()})
    print(json.dumps({'synthetic_only': True, 'client': 'KeePassXC', 'cases': results}))


if __name__ == '__main__':
    main()
