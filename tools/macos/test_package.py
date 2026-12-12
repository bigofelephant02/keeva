"""Inspect a component package without launching or installing its payload."""
import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

import chrome_host
from package import (
    RELEASE_APP_ENTITLEMENTS,
    RELEASE_HELPER_ENTITLEMENTS,
    assert_hardened_runtime,
    assert_release_entitlements,
)


REPO_ROOT = Path(__file__).resolve().parents[2]
EXTENSION_MANIFEST = REPO_ROOT / 'extensions/chrome/manifest.json'


def check_manifest(file, helper):
    key = json.loads(EXTENSION_MANIFEST.read_text(encoding='utf-8'))['key']
    digest = hashlib.sha256(base64.b64decode(key)).hexdigest()[:32]
    extension = ''.join(chr(ord('a') + int(char, 16)) for char in digest)
    assert json.loads(file.read_text()) == {
        'name': 'tech.taicheng.keelune', 'description': 'Keelune', 'type': 'stdio',
        'path': str(helper), 'allowed_origins': [f'chrome-extension://{extension}/'],
    }


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp).resolve()
    expanded = root / 'expanded'
    subprocess.run(['pkgutil', '--expand-full', sys.argv[1], expanded], check=True)
    info = ET.parse(expanded / 'PackageInfo').getroot()
    assert info.get('install-location') == '/'
    assert info.find('./relocate/bundle') is None
    payload = expanded / 'Payload'
    app = payload / 'Applications/Keelune.app'
    with (app / 'Contents/Info.plist').open('rb') as stream:
        bundle = plistlib.load(stream)
    assert bundle['CFBundleIdentifier'] == 'tech.taicheng.keelune'
    assert os.access(app / 'Contents/MacOS' / bundle['CFBundleExecutable'], os.X_OK)
    helper = Path('/Applications/Keelune.app/Contents/Helpers/KeeluneNativeMessagingHost')
    helper_bin = payload / helper.relative_to('/')
    assert os.access(helper_bin, os.X_OK)
    for binary, expected in (
        (app, RELEASE_APP_ENTITLEMENTS),
        (helper_bin, RELEASE_HELPER_ENTITLEMENTS),
    ):
        subprocess.run(['codesign', '--verify', '--strict', '--deep', binary], check=True)
        assert_hardened_runtime(binary)
        assert_release_entitlements(binary, expected)
    manifest = payload / 'Library/Google/Chrome/NativeMessagingHosts/tech.taicheng.keelune.json'
    check_manifest(manifest, helper)

    home = root / 'synthetic home'
    dev_manifest = home / 'Library/Application Support/Google/Chrome/NativeMessagingHosts/tech.taicheng.keelune.json'
    chrome_host.register(home, app)
    check_manifest(dev_manifest, app / 'Contents/Helpers/KeeluneNativeMessagingHost')
    for invalid_app in (Path('relative.app'), Path('/dir/../app'), Path('/path\nline.app'), Path('/tab\t.app'), Path('/control\x7f.app')):
        try:
            chrome_host.write_manifest(dev_manifest, invalid_app)
        except ValueError:
            pass
        else:
            raise AssertionError(f'Accepted invalid app path {invalid_app!r}')
    check_manifest(dev_manifest, app / 'Contents/Helpers/KeeluneNativeMessagingHost')
    chrome_host.unregister(home)
    chrome_host.unregister(home)
    assert not dev_manifest.exists()
print('Verified package, signed application, native manifest and development registration.')
