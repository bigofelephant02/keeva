"""Inspect the DMG and embedded installer without launching or installing it."""
from contextlib import contextmanager
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import chrome_host
from package import (
    RELEASE_APP_ENTITLEMENTS,
    RELEASE_HELPER_ENTITLEMENTS,
    assert_hardened_runtime,
    assert_release_entitlements,
    leaf_certificate_sha1,
)
from installer.checksums import verify_sha256sums
from installer.chrome_manifest import verify_manifest
from installer.spec import assert_no_forbidden_ui_terms, load_spec


def inspect_expanded(expanded: Path) -> Path:
    """Validate resources, fixed installation scope, component and signed payload."""
    spec = load_spec()
    distribution = ET.parse(expanded / 'Distribution').getroot()
    assert distribution.findtext('title') == spec.app_name, 'Unexpected Installer title'
    assert distribution.find('product').get('id') == spec.macos.product_id, 'Unexpected product identifier'
    options = distribution.find('options')
    assert options.get('hostArchitectures') == spec.macos.arch, 'Unexpected Installer architecture'
    assert options.get('customize') == 'never', 'Installer must not offer component customization'
    assert options.get('rootVolumeOnly') == 'true', 'Installer must target only the root volume'
    versions = distribution.findall('./allowed-os-versions/os-version')
    assert len(versions) == 1 and versions[0].attrib == {'min': spec.macos.min_os}, 'Unexpected minimum macOS'
    assert distribution.find('domains') is None, 'Omit domains so Installer skips the multi-domain chooser'
    for tag, filename in (
        ('background', 'background.png'), ('background-darkAqua', 'background-dark.png'),
        ('welcome', 'welcome.html'), ('conclusion', 'conclusion.html'),
    ):
        assert distribution.find(tag).get('file') == filename, f'Missing Installer reference: {tag}'
    for name in ('background.png', 'background@2x.png', 'background-dark.png',
                 'background-dark@2x.png', 'welcome.html', 'conclusion.html'):
        matches = list((expanded / 'Resources').rglob(name))
        assert len(matches) == 1 and matches[0].is_file(), f'Missing or duplicate Installer resource: {name}'
        if name.endswith('.html'):
            html = matches[0].read_text(encoding='utf-8')
            assert_no_forbidden_ui_terms(html, spec)
            assert spec.macos.install_app_path in html, f'Missing installation target: {name}'
            title = spec.copy['install_title' if name == 'welcome.html' else 'macos_done_title']
            assert title in html, f'Missing Installer heading: {name}'
            assert f'v{spec.release_version}' not in html and f'v{spec.version_short}' not in html, (
                f'Unexpected visible application version: {name}'
            )
            assert 'Apple 芯片' not in html, f'Unexpected visible architecture: {name}'
        else:
            assert matches[0].read_bytes().startswith(b'\x89PNG\r\n\x1a\n'), f'Invalid PNG: {name}'

    references = [item for item in distribution.findall('pkg-ref') if item.text and item.text.strip()]
    assert len(references) == 1, 'Expected one embedded component'
    reference = references[0]
    assert reference.get('id') == spec.macos.component_id, 'Unexpected component identifier'
    component_name = reference.text.strip().removeprefix('#')
    assert Path(component_name).name == component_name, 'Component reference must be a basename'
    component = expanded / component_name
    info = ET.parse(component / 'PackageInfo').getroot()
    assert info.get('identifier') == spec.macos.component_id, 'Unexpected component receipt'
    assert info.get('version') == reference.get('version'), 'Component version differs from Distribution'
    assert info.get('install-location') == '/', 'Component must install from the system root'
    assert info.find('./relocate/bundle') is None, 'App must not relocate on upgrade'
    for name in ('preinstall', 'postinstall'):
        script = component / 'Scripts' / name
        assert script.is_file() and os.access(script, os.X_OK), f'Missing executable script: {name}'
    payload = component / 'Payload'
    app = payload / Path(spec.macos.install_app_path).relative_to('/')
    with (app / 'Contents/Info.plist').open('rb') as stream:
        bundle = plistlib.load(stream)
    assert bundle['CFBundleIdentifier'] == spec.host_id, 'Unexpected app identifier'
    assert os.access(app / 'Contents/MacOS' / bundle['CFBundleExecutable'], os.X_OK)
    helper = Path(spec.macos.install_app_path) / spec.macos.helper_rel_path
    helper_bin = payload / helper.relative_to('/')
    assert os.access(helper_bin, os.X_OK)
    app_leaf = leaf_certificate_sha1(app)
    assert app_leaf == leaf_certificate_sha1(helper_bin), 'App and helper certificates differ'
    for binary, identifier, expected in (
        (app, spec.host_id, RELEASE_APP_ENTITLEMENTS),
        (helper_bin, spec.host_id + '.bridge', RELEASE_HELPER_ENTITLEMENTS),
    ):
        requirement = f'=identifier "{identifier}" and certificate leaf = H"{app_leaf}"'
        subprocess.run(['codesign', '--verify', '--strict', '--deep', '-R', requirement, binary], check=True)
        assert_hardened_runtime(binary)
        assert_release_entitlements(binary, expected)
    manifest = payload / Path(spec.macos.system_manifest_path).relative_to('/')
    verify_manifest(manifest, spec, str(helper))
    return app


@contextmanager
def mounted_disk_image(artifact: Path):
    with tempfile.TemporaryDirectory() as temp:
        mount = Path(temp).resolve() / 'mount'
        mount.mkdir()
        subprocess.run(['hdiutil', 'attach', '-readonly', '-nobrowse',
                        '-mountpoint', mount, artifact], check=True)
        try:
            yield mount
        finally:
            subprocess.run(['hdiutil', 'detach', mount, '-force'], check=True)


def inspect_package(artifact: Path, *, expanded_out: Path | None = None) -> None:
    verified = verify_sha256sums(artifact.parent / 'SHA256SUMS.txt', artifact.parent)
    assert artifact.name in verified, 'Package checksum is missing'
    if artifact.suffix == '.dmg':
        spec = load_spec()
        with mounted_disk_image(artifact) as mount:
            visible = sorted(path.name for path in mount.iterdir() if not path.name.startswith('.'))
            assert visible == [f'{spec.app_name}.pkg'], 'DMG must contain only the PKG installer'
            volume_icon = mount / '.VolumeIcon.icns'
            assert volume_icon.is_file() and volume_icon.read_bytes().startswith(b'icns'), 'Missing volume icon'
            for target in (mount, mount / f'{spec.app_name}.pkg'):
                flag = subprocess.run(['/usr/bin/GetFileInfo', '-aC', target],
                                      check=True, capture_output=True, text=True).stdout.strip()
                assert flag == '1', f'Missing Finder custom icon flag: {target.name}'
            inspect_pkg_file(mount / f'{spec.app_name}.pkg', expanded_out=expanded_out)
    elif artifact.suffix == '.pkg':
        inspect_pkg_file(artifact, expanded_out=expanded_out)
    else:
        raise AssertionError('Expected a DMG or PKG artifact')


def inspect_pkg_file(package: Path, *, expanded_out: Path | None = None) -> None:
    dominfo = subprocess.run(['installer', '-dominfo', '-pkg', package], check=True, capture_output=True, text=True).stdout.strip()
    assert dominfo == '', f'Unexpected installer domains: {dominfo!r}'
    volinfo = subprocess.run(['installer', '-volinfo', '-pkg', package], check=True, capture_output=True, text=True).stdout.strip()
    assert volinfo == '/', f'Unexpected installer volumes: {volinfo!r}'
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp).resolve()
        expanded = expanded_out if expanded_out is not None else root / 'expanded'
        subprocess.run(['pkgutil', '--expand-full', package, expanded], check=True)
        app = inspect_expanded(expanded)
        check_development_registration(root, app)


def check_development_registration(root: Path, app: Path) -> None:
    spec = load_spec()
    home = root / 'synthetic home'
    dev_manifest = home / spec.macos.user_manifest_rel_path
    chrome_host.register(home, app)
    verify_manifest(dev_manifest, spec, str(app / chrome_host.HELPER))
    for invalid_app in (Path('relative.app'), Path('/dir/../app'), Path('/path\nline.app'), Path('/tab\t.app'), Path('/control\x7f.app')):
        try:
            chrome_host.write_manifest(dev_manifest, invalid_app)
        except ValueError:
            pass
        else:
            raise AssertionError(f'Accepted invalid app path {invalid_app!r}')
    verify_manifest(dev_manifest, spec, str(app / chrome_host.HELPER))
    chrome_host.unregister(home)
    chrome_host.unregister(home)
    assert not dev_manifest.exists()


if __name__ == '__main__':
    inspect_package(Path(sys.argv[1]).resolve(strict=True))
    print('Verified artifact, Distribution, resources, signed payload, scripts, manifest and checksums.')
