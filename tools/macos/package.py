"""Package an existing signed Keelune application without changing its bundle."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

from chrome_host import HELPER, HOST, INSTALLED_APP, SYSTEM_MANIFEST, write_manifest


def run(*args):
    subprocess.run(args, check=True)


def leaf_certificate_sha1(path: Path) -> str:
    with tempfile.TemporaryDirectory() as temp:
        prefix = Path(temp) / 'cert-'
        run('codesign', '-d', f'--extract-certificates={prefix}', path)
        leaf = Path(f'{prefix}0')
        if not leaf.is_file():
            raise SystemExit(
                f'Missing signing certificate on {path}. '
                'Set KEELUNE_MACOS_SIGN_IDENTITY in .signing.env (or run tools/macos/setup_signing.sh) '
                'and rebuild with make build-macos-release before packaging.'
            )
        return hashlib.sha1(leaf.read_bytes()).hexdigest()


def assert_hardened_runtime(path: Path) -> None:
    signature = subprocess.run(
        ['codesign', '-dvv', path], check=True, capture_output=True, text=True
    )
    match = re.search(
        r'^CodeDirectory\b.*\bflags=0x([0-9a-fA-F]+)\(([^)]*)\)',
        signature.stderr,
        re.MULTILINE,
    )
    if match is None:
        raise SystemExit(f'Missing CodeDirectory flags on {path.name}.')
    flags = int(match.group(1), 16)
    names = {name.strip() for name in match.group(2).split(',') if name.strip()}
    if (flags & 0x10000) == 0 or 'runtime' not in names:
        raise SystemExit(f'Missing Hardened Runtime on {path.name}: flags=0x{flags:x}({match.group(2)})')
    if (flags & 0x2) != 0 or 'adhoc' in names:
        raise SystemExit(f'Ad-hoc signature not allowed on {path.name}: flags=0x{flags:x}({match.group(2)})')


RELEASE_APP_ENTITLEMENTS = {'com.apple.security.cs.disable-library-validation': True}
RELEASE_HELPER_ENTITLEMENTS = {}


def assert_release_entitlements(path: Path, expected: dict[str, object]) -> None:
    result = subprocess.run(
        ['codesign', '-d', '--entitlements', '-', '--xml', path],
        check=True,
        capture_output=True,
    )
    stderr_text = result.stderr.decode('utf-8', errors='replace')
    if 'warning:' in stderr_text.lower():
        raise SystemExit(
            f'codesign reported an entitlements warning on {path.name}: {stderr_text.strip()}'
        )
    entitlements = plistlib.loads(result.stdout) if result.stdout.strip() else {}
    if entitlements != expected:
        raise SystemExit(
            f'Unexpected Release entitlements on {path.name}: {entitlements!r} (expected {expected!r})'
        )


def build(app, output, identity, profile):
    app = app.resolve(strict=True)
    if profile and not identity:
        raise SystemExit('Notarization requires INSTALLER_IDENTITY.')
    with (app / 'Contents/Info.plist').open('rb') as stream:
        info = plistlib.load(stream)
    if info['CFBundleIdentifier'] != HOST or not os.access(app / HELPER, os.X_OK):
        raise SystemExit('Expected the Keelune application with its executable native host.')
    helper_path = app / HELPER
    app_leaf = leaf_certificate_sha1(app)
    helper_leaf = leaf_certificate_sha1(helper_path)
    if app_leaf != helper_leaf:
        raise SystemExit(
            f'App ({app_leaf}) and helper ({helper_leaf}) must share the same signing certificate.'
        )
    for path, identifier, expected_entitlements in (
        (app, HOST, RELEASE_APP_ENTITLEMENTS),
        (helper_path, HOST + '.bridge', RELEASE_HELPER_ENTITLEMENTS),
    ):
        requirement = f'=identifier "{identifier}" and certificate leaf = H"{app_leaf}"'
        if identity:
            # A signed distribution package needs Developer ID Application signatures.
            requirement += ' and anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
        run('codesign', '--verify', '--deep', '--strict', '-R', requirement, path)
        assert_hardened_runtime(path)
        assert_release_entitlements(path, expected_entitlements)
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
