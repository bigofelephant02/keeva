#!/usr/bin/env python3
"""Build Keelune Release and create its local drag-to-install disk image.

Developer dependencies: pip install -r scripts/requirements-macos-packaging.txt
Run with that environment's Python. Neither it nor this script enters the app.
"""
import hashlib
import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = ROOT / 'apps/desktop/build/macos/Build/Products/Release/Keelune.app'
OUT = ROOT / 'target/distribution'


def run(*args, capture=False):
    return subprocess.run([str(a) for a in args], check=True,
                          stdout=subprocess.PIPE if capture else None).stdout


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def inventory(bundle):
    return {str(p.relative_to(bundle)): ('link:' + str(p.readlink())
            if p.is_symlink() else digest(p))
            for p in bundle.rglob('*') if p.is_symlink() or p.is_file()}


def layout(volume):
    from ds_store import DSStore
    from mac_alias import Alias
    background = volume / '.background/background.tiff'
    with DSStore.open(str(volume / '.DS_Store'), 'w+') as store:
        store['Keelune.app']['Iloc'] = (160, 200)
        store['Applications']['Iloc'] = (480, 200)
        store['.']['bwsp'] = {
            'ShowStatusBar': False, 'ShowToolbar': False, 'ShowTabView': False,
            'ShowPathbar': False, 'ShowSidebar': False,
            'ContainerShowSidebar': False, 'PreviewPaneVisibility': False,
            'SidebarWidth': 0,
            'WindowBounds': '{{180, 160}, {640, 420}}',
        }
        store['.']['vSrn'] = ('long', 1)
        store['.']['icvl'] = ('type', b'icnv')
        store['.']['icvp'] = {
            'viewOptionsVersion': 1, 'backgroundType': 2,
            'backgroundColorRed': 1.0, 'backgroundColorGreen': 1.0,
            'backgroundColorBlue': 1.0,
            'backgroundImageAlias': Alias.for_file(str(background)).to_bytes(),
            'iconSize': 96.0, 'textSize': 13.0, 'gridSpacing': 100.0,
            'gridOffsetX': 0.0, 'gridOffsetY': 0.0,
            'scrollPositionX': 0.0, 'scrollPositionY': 0.0,
            'labelOnBottom': True, 'showIconPreview': True,
            'showItemInfo': False, 'arrangeBy': 'none',
        }


def main():
    # Check dependencies before rebuilding. Never replace an executable in use.
    import ds_store  # noqa: F401
    import mac_alias  # noqa: F401
    executable = BUNDLE / 'Contents/MacOS/Keelune'
    active = subprocess.run(['pgrep', '-f', '^' + re.escape(str(executable)) + '($| )'],
                            capture_output=True)
    if active.returncode != 1:
        raise SystemExit('Close the built Keelune app before packaging it.')
    run(sys.executable, ROOT / 'scripts/run_macos.py', '--build-only')
    info = plistlib.loads((BUNDLE / 'Contents/Info.plist').read_bytes())
    if info['CFBundleName'] != 'Keelune' or info['CFBundleIdentifier'] != 'dev.keeplune.desktop':
        raise SystemExit('Unexpected product identity; refusing to package.')
    architecture = run('lipo', '-archs', executable, capture=True).decode().strip()
    if architecture != 'arm64':
        raise SystemExit('This package currently targets Apple silicon only.')
    entitlements = plistlib.loads(run('codesign', '-d', '--entitlements', ':-',
                                    BUNDLE, capture=True))
    if not entitlements.get('com.apple.security.app-sandbox') or entitlements.get('com.apple.security.get-task-allow'):
        raise SystemExit('Unexpected Release entitlements.')
    expected = inventory(BUNDLE)
    forbidden = [name for name in expected if Path(name).suffix.lower() in
                 {'.kdbx', '.keyx', '.key'} or any(part.lower() in
                 {'fixtures', 'test', 'tests'} for part in Path(name).parts)]
    if forbidden:
        raise SystemExit('Unexpected development resources in product.')
    OUT.mkdir(parents=True, exist_ok=True)
    version = info['CFBundleShortVersionString']
    image = OUT / f'Keelune-{version}-{architecture}.dmg'
    if image.exists():
        raise SystemExit(f'Package already exists: {image}; move it before making a new one.')
    work = Path(tempfile.mkdtemp(prefix='keeplune-package-', dir=ROOT / 'target'))
    mount = work / 'volume'
    mounted = False
    try:
        stage = work / 'stage'
        stage.mkdir()
        run('ditto', BUNDLE, stage / 'Keelune.app')
        (stage / 'Applications').symlink_to('/Applications')
        (stage / '.background').mkdir()
        run('rsvg-convert', '--output', stage / '.background/background.png',
            ROOT.parent / 'assets/macos-installer.svg')
        run('rsvg-convert', '--width', '1280', '--height', '840', '--output',
            stage / '.background/background@2x.png', ROOT.parent / 'assets/macos-installer.svg')
        run('tiffutil', '-cathidpicheck', stage / '.background/background.png',
            stage / '.background/background@2x.png', '-out', stage / '.background/background.tiff')
        (stage / '.background/background.png').unlink()
        (stage / '.background/background@2x.png').unlink()
        raw = work / 'writable.dmg'
        run('hdiutil', 'create', '-quiet', '-srcfolder', stage, '-volname',
            'Keelune', '-fs', 'HFS+', '-format', 'UDRW', raw)
        mount.mkdir()
        run('hdiutil', 'attach', '-quiet', '-nobrowse', '-noautoopen',
            '-mountpoint', mount, raw)
        mounted = True
        layout(mount)
        run('hdiutil', 'detach', '-quiet', mount)
        mounted = False
        pending = work / 'release.dmg'
        run('hdiutil', 'convert', '-quiet', raw, '-format', 'UDZO', '-o', pending)
        run('hdiutil', 'verify', '-quiet', pending)
        run('hdiutil', 'attach', '-quiet', '-readonly', '-nobrowse', '-noautoopen',
            '-mountpoint', mount, pending)
        mounted = True
        if inventory(mount / 'Keelune.app') != expected:
            raise RuntimeError('Packaged application differs from verified Release.')
        if (mount / 'Applications').readlink() != Path('/Applications'):
            raise RuntimeError('Missing installation destination.')
        run('codesign', '--verify', '--deep', '--strict', mount / 'Keelune.app')
        run('hdiutil', 'detach', '-quiet', mount)
        mounted = False
        # Publish only after the final image has been mounted and verified.
        pending.rename(image)
        shutil.copyfile(ROOT / 'docs/user-guide.zh-CN.md', OUT / 'Keelune-使用说明.md')
        manifest = {'version': version, 'build': info['CFBundleVersion'],
                    'architecture': architecture, 'minimum_macos': info['LSMinimumSystemVersion'],
                    'image': image.name, 'sha256': digest(image),
                    'signing': 'ad-hoc; local personal trial; not notarized',
                    'app_files_verified': len(expected),
                    'verification_scope': ['image-checksum', 'mounted-app-byte-identity',
                                           'code-signature', 'resource-exclusion']}
        image.with_suffix('.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
        print(f'Created {image}')
    finally:
        if mounted:
            result = subprocess.run(['hdiutil', 'detach', '-quiet', str(mount)])
            mounted = result.returncode != 0
        # A failed detach must never lead to recursive deletion of a mounted app.
        if not mounted:
            shutil.rmtree(work)
        else:
            print(f'Volume remains mounted; retained packaging workspace: {work}', file=sys.stderr)


if __name__ == '__main__':
    main()
