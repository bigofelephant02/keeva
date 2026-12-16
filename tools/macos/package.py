"""Package a signed Keeva application as a DMG containing its PKG installer."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from chrome_host import HELPER, HOST, INSTALLED_APP, SPEC, SYSTEM_MANIFEST, write_manifest
from installer.assets import generate_macos_assets
from installer.checksums import write_sha256sums
from installer.spec import InstallerSpec


def run(*args):
    subprocess.run(args, check=True)


def app_icon_path(app: Path, info: dict[str, object]) -> Path:
    filename = info.get('CFBundleIconFile', 'AppIcon')
    if not isinstance(filename, str) or not filename or Path(filename).name != filename:
        raise SystemExit('Invalid application icon filename.')
    if not filename.endswith('.icns'):
        filename += '.icns'
    icon = app / 'Contents/Resources' / filename
    if not icon.is_file():
        raise SystemExit(f'Missing application icon: {icon}')
    return icon


def set_finder_icon(icon_path: Path, target_path: Path) -> None:
    script = '''ObjC.import('AppKit');
function run(args) {
    const image = $.NSImage.alloc.initWithContentsOfFile($(args[0]));
    if (image.isNil()) return 'missing';
    return $.NSWorkspace.sharedWorkspace.setIconForFileOptions(image, $(args[1]), 0) ? 'ok' : 'fail';
}
'''
    result = subprocess.run(
        ['/usr/bin/osascript', '-l', 'JavaScript', '-', icon_path, target_path],
        input=script, capture_output=True, text=True, check=True,
    )
    if result.stdout.strip() != 'ok':
        raise SystemExit(f'Unable to set Finder icon on {target_path.name}.')


def leaf_certificate_sha1(path: Path) -> str:
    with tempfile.TemporaryDirectory() as temp:
        prefix = Path(temp) / 'cert-'
        run('codesign', '-d', f'--extract-certificates={prefix}', path)
        leaf = Path(f'{prefix}0')
        if not leaf.is_file():
            raise SystemExit(
                f'Missing signing certificate on {path}. '
                'Set KEEVA_MACOS_SIGN_IDENTITY in .signing.env (see .signing.env.example) '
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


def generate_scripts(directory: Path, spec: InstallerSpec) -> None:
    """Render Installer scripts using only macOS system interpreters."""
    directory.mkdir(parents=True)
    preinstall = f'''#!/bin/sh
set -eu
find_pids() {{
    /bin/ps -ww -axo pid=,comm= | /usr/bin/awk -v self="$$" -v app={shlex.quote(spec.macos.install_app_path)} '
        {{pid=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "")}}
        pid != self && index($0, app "/") == 1 {{print pid}}
    '
}}
conflict() {{
    printf '%s\\n' {shlex.quote(f"{spec.copy['conflict_title']}：{spec.copy['conflict_message']}")} >&2
    exit 1
}}
confirm_close() {{
    if [ "$(/usr/bin/id -u)" -eq 0 ]; then
        console_user=$(/usr/bin/stat -f '%Su' /dev/console) || return 1
        case "$console_user" in ''|root|loginwindow|_mbsetupuser) return 1 ;; esac
        console_uid=$(/usr/bin/id -u "$console_user") || return 1
        set -- /bin/launchctl asuser "$console_uid" /usr/bin/osascript
    else
        set -- /usr/bin/osascript
    fi
    "$@" -l JavaScript - {shlex.quote(spec.copy['conflict_title'])} {shlex.quote(spec.copy['macos_conflict_prompt'])} {shlex.quote(spec.copy['macos_conflict_close_button'])} {shlex.quote(spec.copy['macos_conflict_cancel_button'])} <<'JAVASCRIPT'
ObjC.import('CoreFoundation');
function run(args) {{
    const response = Ref('Q');
    const error = $.CFUserNotificationDisplayAlert(0, 2, null, null, null,
        $(args[0]), $(args[1]), $(args[2]), $(args[3]), null, response);
    return error === 0 && (Number(response[0]) & 0x3) === 0 ? 'close' : 'cancel';
}}
JAVASCRIPT
}}
pids=$(find_pids)
[ -n "$pids" ] || exit 0
[ -z "${{COMMAND_LINE_INSTALL:-}}" ] || conflict
choice=$(confirm_close) || conflict
[ "$choice" = close ] || conflict
# Only the confirmed installation target's processes may be terminated.
pids=$(find_pids)
[ -n "$pids" ] || exit 0
for pid in $pids; do /bin/kill -TERM "$pid" 2>/dev/null || :; done
attempt=0
while [ "$attempt" -lt 25 ]; do
    [ -n "$(find_pids)" ] || exit 0
    /bin/sleep 0.2
    attempt=$((attempt + 1))
done
# Re-query after waiting so stale PID snapshots are not reused.
pids=$(find_pids)
for pid in $pids; do /bin/kill -KILL "$pid" 2>/dev/null || :; done
attempt=0
while [ "$attempt" -lt 10 ]; do
    [ -n "$(find_pids)" ] || exit 0
    /bin/sleep 0.2
    attempt=$((attempt + 1))
done
[ -z "$(find_pids)" ] || conflict
'''
    postinstall = r'''#!/bin/sh
set -eu
user="${SUDO_USER:-${USER:-}}"
case "$user" in
    ''|root|loginwindow|_mbsetupuser)
        user=$(/usr/bin/stat -f '%Su' /dev/console) ;;
esac
case "$user" in ''|root|loginwindow|_mbsetupuser) exit 0 ;; esac
if [ "$(/usr/bin/id -u)" -eq 0 ]; then
    home=$(/usr/bin/dscl . -read "/Users/$user" NFSHomeDirectory 2>/dev/null) || exit 0
    home="${home#NFSHomeDirectory: }"
else
    [ "$user" = "$(/usr/bin/id -un)" ] || exit 0
    home="${HOME:-}"
fi
case "$home" in /*) ;; *) exit 0 ;; esac
/usr/bin/osascript -l JavaScript - "$home" <<'JAVASCRIPT'
ObjC.import('Foundation');
ObjC.bindFunction('openat', ['int', ['int', 'char *', 'int']]);
ObjC.bindFunction('unlinkat', ['int', ['int', 'char *', 'int']]);
ObjC.bindFunction('close', ['int', ['int']]);
function run(args) {
    const home = args[0];
    const manager = $.NSFileManager.defaultManager;
    const manifest = home + '/' + USER_MANIFEST;
    function attributes(path) {
        const value = manager.attributesOfItemAtPathError($(path), null);
        return value.isNil() ? null : ObjC.deepUnwrap(value);
    }
    const parts = manifest.split('/');
    if (parts.slice(1).some(part => !part || part === '..' || part === '.')) return;
    let directory = $.openat(-2, '/', DIRECTORY_FLAGS);
    if (directory < 0) return;
    try {
        for (let i = 1; i < parts.length - 1; i++) {
            const next = $.openat(directory, parts[i], DIRECTORY_FLAGS);
            if (next < 0) return;
            $.close(directory);
            directory = next;
        }
        cleanup(directory, parts[parts.length - 1]);
    } finally {
        $.close(directory);
    }
    function cleanup(directory, filename) {
        const before = attributes(manifest);
        if (!before || before.NSFileType !== 'NSFileTypeRegular' || before.NSFileSize >= 65536) return;
        const descriptor = $.openat(directory, filename, FILE_FLAGS);
        if (descriptor < 0) return;
        const handle = $.NSFileHandle.alloc.initWithFileDescriptorCloseOnDealloc(descriptor, true);
        let raw;
        let text;
        try {
            raw = handle.readDataOfLength(65536);
            if (!raw || raw.isNil() || raw.length >= 65536) return;
            text = $.NSString.alloc.initWithDataEncoding(raw, $.NSUTF8StringEncoding);
        } catch (_) {
            return;
        } finally {
            try { handle.closeFile; } catch (_) {}
        }
        if (text.isNil()) return;
        let data;
        try { data = JSON.parse(ObjC.unwrap(text)); } catch (_) { return; }
        if (!data || data.name !== HOST || typeof data.path !== 'string') return;
        const helper = data.path;
        if (!helper.startsWith('/') || helper.startsWith('//') || /[\u0000-\u001f\u007f-\u009f]/.test(helper)
            || helper.split('/').some(part => part === '..' || part === '.')) return;
        const suffix = '/' + APP_NAME + '.app/' + HELPER;
        if (!helper.endsWith(suffix)) return;
        const app = helper.slice(0, -('/' + HELPER).length);
        if (manager.fileExistsAtPath($(app))) {
            const info = $.NSDictionary.dictionaryWithContentsOfFile($(app + '/Contents/Info.plist'));
            if (info.isNil() || ObjC.unwrap(info.objectForKey('CFBundleIdentifier')) !== HOST) return;
        }
        const after = attributes(manifest);
        if (!after || after.NSFileType !== 'NSFileTypeRegular'
            || before.NSFileSystemNumber !== after.NSFileSystemNumber
            || before.NSFileSystemFileNumber !== after.NSFileSystemFileNumber) return;
        $.unlinkat(directory, filename, 0);
    }
}
JAVASCRIPT
'''
    constants = '\n'.join(
        f'const {name} = {json.dumps(value, ensure_ascii=False)};'
        for name, value in (
            ('USER_MANIFEST', spec.macos.user_manifest_rel_path), ('HOST', spec.host_id),
            ('APP_NAME', spec.app_name), ('HELPER', spec.macos.helper_rel_path),
            ('DIRECTORY_FLAGS', os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW),
            ('FILE_FLAGS', os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK),
        )
    )
    postinstall = postinstall.replace("ObjC.import('Foundation');", "ObjC.import('Foundation');\n" + constants)
    for name, text in (('preinstall', preinstall), ('postinstall', postinstall)):
        script = directory / name
        script.write_text(text, encoding='utf-8')
        script.chmod(0o755)


def write_distribution(path: Path, spec: InstallerSpec, version: str, component: Path) -> None:
    """Keep the component fixed to the local system's Applications directory."""
    distribution = ET.Element('installer-gui-script', {'minSpecVersion': '2'})
    ET.SubElement(distribution, 'title').text = spec.app_name
    ET.SubElement(distribution, 'product', {'id': spec.macos.product_id, 'version': version})
    ET.SubElement(distribution, 'options', {
        'customize': 'never', 'hostArchitectures': spec.macos.arch, 'require-scripts': 'false',
        'rootVolumeOnly': 'true',
    })
    ET.SubElement(distribution, 'allowed-os-versions').append(
        ET.Element('os-version', {'min': spec.macos.min_os})
    )
    for tag, filename in (
        ('background', 'background.png'), ('background-darkAqua', 'background-dark.png'),
        ('welcome', 'welcome.html'), ('conclusion', 'conclusion.html'),
    ):
        attributes = {'file': filename, 'mime-type': 'image/png' if tag.startswith('background') else 'text/html'}
        if tag.startswith('background'):
            attributes.update({'alignment': 'left', 'scaling': 'none'})
        ET.SubElement(distribution, tag, attributes)
    outline = ET.SubElement(distribution, 'choices-outline')
    ET.SubElement(outline, 'line', {'choice': 'keeva'})
    choice = ET.SubElement(distribution, 'choice', {'id': 'keeva', 'visible': 'false', 'title': spec.app_name})
    ET.SubElement(choice, 'pkg-ref', {'id': spec.macos.component_id})
    ET.SubElement(distribution, 'pkg-ref', {
        'id': spec.macos.component_id, 'version': version, 'onConclusion': 'none',
    }).text = component.name
    ET.indent(distribution)
    ET.ElementTree(distribution).write(path, encoding='utf-8', xml_declaration=True)


def build(app, output, identity, profile):
    if output.suffix not in ('.pkg', '.dmg'):
        raise SystemExit('Expected a .dmg or .pkg output path.')
    app = app.resolve(strict=True)
    if profile and not identity:
        raise SystemExit('Notarization requires INSTALLER_IDENTITY.')
    with (app / 'Contents/Info.plist').open('rb') as stream:
        info = plistlib.load(stream)
    if info['CFBundleIdentifier'] != HOST or not os.access(app / HELPER, os.X_OK):
        raise SystemExit('Expected the Keeva application with its executable native host.')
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
        scripts = stage / 'scripts'
        generate_scripts(scripts, SPEC)
        component = stage / 'Keeva-component.pkg'
        run('pkgbuild', '--root', payload, '--component-plist', components, '--install-location', '/',
            '--ownership', 'recommended', '--identifier', SPEC.macos.component_id,
            '--version', info['CFBundleVersion'], '--scripts', scripts, component)
        resources = stage / 'Resources'
        generate_macos_assets(resources, SPEC)
        distribution = stage / 'distribution.xml'
        write_distribution(distribution, SPEC, info['CFBundleVersion'], component)
        product = stage / 'Keeva-product.pkg'
        run('productbuild', '--distribution', distribution, '--resources', resources,
            '--package-path', stage, product)
        # productbuild copies only resources directly referenced by Distribution.
        expanded = stage / 'expanded'
        run('pkgutil', '--expand', product, expanded)
        for name in ('background@2x.png', 'background-dark@2x.png'):
            run('ditto', resources / name, expanded / 'Resources' / name)
        unsigned = stage / 'Keeva-unsigned.pkg'
        run('pkgutil', '--flatten', expanded, unsigned)
        package = stage / f'{SPEC.app_name}.pkg'
        if identity:
            run('productsign', '--sign', identity, '--timestamp', unsigned, package)
        else:
            unsigned.replace(package)
        if profile:
            run('xcrun', 'notarytool', 'submit', package, '--keychain-profile', profile, '--wait')
            run('xcrun', 'stapler', 'staple', package)
            run('xcrun', 'stapler', 'validate', package)
        if output.suffix == '.dmg':
            icon = app_icon_path(app, info)
            dmg_root = stage / 'dmg'
            dmg_root.mkdir()
            package.replace(dmg_root / package.name)
            run('ditto', icon, dmg_root / '.VolumeIcon.icns')
            rw_dmg = stage / f'{SPEC.app_name}-rw.dmg'
            run('hdiutil', 'create', '-volname', SPEC.app_name, '-srcfolder', dmg_root,
                '-fs', 'HFS+', '-ov', '-format', 'UDRW', rw_dmg)
            mount = stage / 'mount'
            mount.mkdir()
            run('hdiutil', 'attach', '-readwrite', '-nobrowse', '-noverify',
                '-mountpoint', mount, rw_dmg)
            try:
                run('/usr/bin/SetFile', '-a', 'C', mount)
                set_finder_icon(icon, mount / package.name)
            finally:
                run('hdiutil', 'detach', mount, '-force')
            dmg = stage / f'{SPEC.app_name}.dmg'
            run('hdiutil', 'convert', rw_dmg, '-format', 'UDZO', '-ov', '-o', dmg)
            if profile:
                run('xcrun', 'notarytool', 'submit', dmg, '--keychain-profile', profile, '--wait')
                run('xcrun', 'stapler', 'staple', dmg)
                run('xcrun', 'stapler', 'validate', dmg)
            dmg.replace(output)
            set_finder_icon(icon, output)
        else:
            package.replace(output)
    write_sha256sums((output,), output.parent / 'SHA256SUMS.txt')
    print(output)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('output', type=Path)
    build_args = parser.parse_args()
    os.umask(0o022)
    build(build_args.app, build_args.output.resolve(), os.getenv('INSTALLER_IDENTITY'), os.getenv('NOTARY_PROFILE'))
