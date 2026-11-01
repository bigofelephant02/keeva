#!/usr/bin/env python3
"""Build/sign an internal sandbox probe; never opens it or invokes Cargo."""
import argparse
import json
import plistlib
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
MARKER = b'KEEPLUNE_SYNTHETIC_SINGLE_SELECTION_PROBE_V1\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--identity', default='-', help='Explicit signing identity, default ad-hoc internal probe')
    variants = parser.add_mutually_exclusive_group()
    variants.add_argument('--metadata-sync', action='store_true', help='Use a separate fixed synthetic workspace and identity for event-only parent sync validation')
    variants.add_argument('--volume-sync', action='store_true', help='Use a separate fixed synthetic workspace and identity for volume sync validation')
    args = parser.parse_args()
    work = ROOT / ('target/ui-acceptance/single-selection-metadata-probe' if args.metadata_sync else ('target/ui-acceptance/single-selection-volume-probe' if args.volume_sync else 'target/ui-acceptance/single-selection-probe'))
    if work.is_symlink():
        raise RuntimeError('Symlink workspace refused')
    work.mkdir(parents=True, exist_ok=True)
    marker = work / '.marker'
    if marker.exists():
        if marker.is_symlink() or marker.read_bytes() != MARKER:
            raise RuntimeError('Synthetic marker mismatch')
    else:
        if any(work.iterdir()):
            raise RuntimeError('Nonempty unmarked workspace refused')
        marker.write_bytes(MARKER)
    target = work / 'selected-output.bin'
    sibling = work / 'unauthorized-sibling.bin'
    metadata_sibling = work / 'metadata-unauthorized-sibling.bin'
    if target.exists() or target.is_symlink() or sibling.exists() or sibling.is_symlink() or metadata_sibling.exists() or metadata_sibling.is_symlink():
        raise RuntimeError('Existing probe output preserved; no overwrite or automatic cleanup')
    app = work / 'SingleSelectionProbe.app'
    if app.exists() or app.is_symlink():
        raise RuntimeError('Existing helper preserved; stop/remove it explicitly before rebuilding')
    contents = app / 'Contents'
    executable = contents / 'MacOS/SingleSelectionProbe'
    executable.parent.mkdir(parents=True)
    info = {'CFBundleExecutable': 'SingleSelectionProbe', 'CFBundleIdentifier': ('dev.keeplune.single.selection.metadata.probe' if args.metadata_sync else ('dev.keeplune.single.selection.volume.probe' if args.volume_sync else 'dev.keeplune.single.selection.probe')),
            'CFBundleName': 'Synthetic Single Selection Probe', 'CFBundlePackageType': 'APPL',
            'CFBundleVersion': '1', 'CFBundleShortVersionString': '1.0', 'NSHighResolutionCapable': True}
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    entitlements = work / 'probe.entitlements'
    entitlements.write_bytes(plistlib.dumps({'com.apple.security.app-sandbox': True,
                                           'com.apple.security.files.user-selected.read-write': True}))
    source = ROOT / 'foundation/harness/single_selection_probe.swift'
    generated = work / 'single_selection_probe.swift'
    generated.write_text(source.read_text().replace('__SYNTHETIC_OUTPUT_PATH__', str(target)).replace('__VOLUME_SYNC__', 'true' if args.volume_sync else 'false').replace('__METADATA_SYNC__', 'true' if args.metadata_sync else 'false'))
    subprocess.run(['swiftc', '-swift-version', '6', '-warnings-as-errors', '-parse-as-library',
                    str(generated), '-framework', 'AppKit', '-o', str(executable)], check=True, cwd=ROOT)
    subprocess.run(['codesign', '--force', '--sign', args.identity, '--entitlements', str(entitlements),
                    str(app)], check=True, cwd=ROOT)
    subprocess.run(['codesign', '--verify', '--strict', str(app)], check=True, cwd=ROOT)
    print(json.dumps({'app': str(app), 'target': str(target), 'sandbox': True,
                      'bundle': info['CFBundleIdentifier'], 'automatically_launched': False,
                      'receipt_relative_to_sandbox': 'Data/Library/Application Support/SingleSelectionProbe/result.json'}))


if __name__ == '__main__':
    main()
