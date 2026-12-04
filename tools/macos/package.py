"""Package an existing signed Keelune application without changing its bundle."""
import argparse
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

from chrome_host import HELPER, HOST, INSTALLED_APP, SYSTEM_MANIFEST, write_manifest


def run(*args):
    subprocess.run(args, check=True)


def build(app, output, identity, profile):
    app = app.resolve(strict=True)
    if profile and not identity:
        raise SystemExit('Notarization requires INSTALLER_IDENTITY.')
    with (app / 'Contents/Info.plist').open('rb') as stream:
        info = plistlib.load(stream)
    if info['CFBundleIdentifier'] != HOST or not os.access(app / HELPER, os.X_OK):
        raise SystemExit('Expected the Keelune application with its executable native host.')
    for path, identifier in ((app, HOST), (app / HELPER, HOST + '.bridge')):
        requirement = f'=anchor apple generic and identifier "{identifier}" and certificate leaf[subject.OU] = "A4KKS99F42"'
        if identity:
            # A signed distribution package needs Developer ID Application signatures.
            requirement += ' and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
        run('codesign', '--verify', '--deep', '--strict', '-R', requirement, path)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        stage = Path(temp)
        payload = stage / 'root'
        destination = payload / INSTALLED_APP.relative_to('/')
        destination.parent.mkdir(parents=True)
        run('ditto', app, destination)
        write_manifest(payload / SYSTEM_MANIFEST, INSTALLED_APP)
        components = stage / 'components.plist'
        # Installer must keep Chrome's absolute helper path valid during upgrades.
        with components.open('wb') as stream:
            plistlib.dump([{'RootRelativeBundlePath': str(INSTALLED_APP.relative_to('/')),
                            'BundleIsRelocatable': False, 'BundleIsVersionChecked': True,
                            'BundleHasStrictIdentifier': True, 'BundleOverwriteAction': 'upgrade'}], stream)
        package = stage / 'Keelune.pkg'
        signing = ['--sign', identity, '--timestamp'] if identity else []
        run('pkgbuild', '--root', payload, '--component-plist', components, '--install-location', '/',
            '--ownership', 'recommended', '--identifier', HOST + '.installer',
            '--version', info['CFBundleVersion'], *signing, package)
        if profile:
            run('xcrun', 'notarytool', 'submit', package, '--keychain-profile', profile, '--wait')
            run('xcrun', 'stapler', 'staple', package)
            run('xcrun', 'stapler', 'validate', package)
        package.replace(output)
    print(output)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('output', type=Path)
    build_args = parser.parse_args()
    os.umask(0o022)
    build(build_args.app, build_args.output.resolve(), os.getenv('INSTALLER_IDENTITY'), os.getenv('NOTARY_PROFILE'))
