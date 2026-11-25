#!/usr/bin/env python3
"""Run macOS integration in an isolated generated app, never the user's app instance."""
import sys as _s, pathlib as _p; _s.path[:0] = [str(x) for x in (_p.Path(__file__).resolve().parent, _p.Path(__file__).resolve().parents[1]) if str(x) not in _s.path]  # l2-path-bootstrap
from pathlib import Path
import os
import argparse
import re
import hashlib
import shlex
import shutil
import subprocess
from macos_build_environment import macos_build_environment, verify_macos_deployment
ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'apps/desktop'
WORK = ROOT / 'target/desktop-integration-source'

def main():
    global WORK
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-only', action='store_true')
    parser.add_argument('--isolation', help='Separate generated workspace and bundle suffix; lowercase letters, numbers and hyphens')
    args = parser.parse_args()
    if args.isolation:
        if not re.fullmatch(r'[a-z][a-z0-9-]{0,47}', args.isolation):
            raise SystemExit('Invalid isolation name')
        WORK = ROOT / 'target' / ('desktop-integration-' + args.isolation)
    # Never replace a generated app that may have become a human test window.
    for configuration in ['Debug', 'Release']:
        executable = WORK / 'build/macos/Build/Products' / configuration / 'KeepluneIntegration.app/Contents/MacOS/KeepluneIntegration'
        if executable.exists():
            running = subprocess.run(['pgrep','-f','^'+re.escape(str(executable))+'($| )'], capture_output=True)
            if running.returncode == 0:
                raise SystemExit('Isolated app is running; choose a fresh --isolation name')
            if running.returncode != 1:
                raise SystemExit('Cannot verify isolated app lifecycle; choose a fresh workspace')
    marker = WORK / '.keeplune-integration-source'
    if WORK.exists() and (not marker.is_file() or marker.read_bytes() != b'generated-test-source-v1\n'):
        raise SystemExit('Refuse unknown integration workspace')
    WORK.mkdir(parents=True, exist_ok=True)
    marker.write_bytes(b'generated-test-source-v1\n')
    shutil.copytree(SOURCE, WORK, dirs_exist_ok=True, ignore=shutil.ignore_patterns('build', '.dart_tool', 'ephemeral', '.DS_Store'))
    # Same directory depth under target/ keeps the repository-native references
    # valid. A distinct bundle ID, name, sandbox container and output path prevent
    # foreground/VM-service discovery from targeting a running user application.
    config = WORK / 'macos/Runner/Configs/AppInfo.xcconfig'
    text = config.read_text().replace('PRODUCT_NAME = Keelune', 'PRODUCT_NAME = KeepluneIntegration').replace('dev.keeplune.desktop', 'dev.keeplune.integration' + ('.' + args.isolation if args.isolation else ''))
    config.write_text(text)
    for path in [WORK / 'macos/Runner.xcodeproj/project.pbxproj', WORK / 'macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme']:
        path.write_text(path.read_text().replace('Keelune.app', 'KeepluneIntegration.app'))
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    subprocess.run(['cargo', 'build', *cargo, '--locked', '-p', 'vault_native', '--features', 'local-product', '--release', '--target-dir', 'target/local-product'], cwd=ROOT, env=macos_build_environment(), check=True)
    verify_macos_deployment(ROOT / 'target/local-product/release/libvault_native.a')
    if args.build_only:
        subprocess.run(['fvm', 'flutter', '--no-version-check', 'pub', 'get', '--offline'], cwd=WORK, env=macos_build_environment(), check=True)
        subprocess.run(['fvm', 'flutter', '--no-version-check', 'build', 'macos', '--release', '--no-pub'], cwd=WORK, env=macos_build_environment(), check=True)
        bundle = WORK / 'build/macos/Build/Products/Release/KeepluneIntegration.app'
        verify_macos_deployment(bundle / 'Contents/MacOS/KeepluneIntegration')
        for item in [bundle/'Contents/Frameworks/App.framework', bundle]:
            command = ['codesign','--force','--sign','-','--timestamp=none']
            if item == bundle: command += ['--entitlements',str(WORK/'macos/Runner/Release.entitlements')]
            subprocess.run([*command,str(item)],cwd=ROOT,check=True)
        subprocess.run(['codesign','--verify','--deep','--strict',str(bundle)],cwd=ROOT,check=True)
        print('Built independent integration app: ' + str(bundle))
        return
    fixture = ROOT / 'target/desktop-fixtures/synthetic.kdbx' 
    checksum = fixture.with_suffix('.sha256')
    if not fixture.is_file() or not checksum.is_file() or checksum.read_text().strip() != hashlib.sha256(fixture.read_bytes()).hexdigest():
        raise SystemExit('Prepare a checksum-pinned synthetic fixture in target/desktop-fixtures before this internal verification')
    subprocess.run(['fvm', 'flutter', '--no-version-check', 'pub', 'get', '--offline'], cwd=WORK, env=macos_build_environment(), check=True)
    subprocess.run(['fvm', 'flutter', '--no-version-check', 'test', 'integration_test/app_smoke_test.dart', '-d', 'macos'], cwd=WORK, env=macos_build_environment(), check=True)
    print('PASS: isolated macOS integration app; original build and sandbox container unchanged')

if __name__ == '__main__':
    main()
