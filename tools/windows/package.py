"""Render the native Windows installer, or compile it with Inno Setup 6.6+."""
import argparse
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import struct
import subprocess
import sys
import unicodedata

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.assets import generate_windows_assets
from installer.checksums import write_sha256sums
from installer.chrome_manifest import write_manifest_atomic
from installer.spec import assert_no_forbidden_ui_terms, load_spec

TEMPLATE = Path(__file__).with_name('keeva.iss.in')
PREVIEW_HELPER = r'C:\Users\合成用户\AppData\Local\Programs\Keeva\KeevaNativeMessagingHost.exe'
PE_MACHINES = {'x64': 0x8664, 'arm64': 0xAA64}


def reject_control_chars(value: str) -> str:
    if any(unicodedata.category(char) == 'Cc' for char in value):
        raise ValueError('Installer input contains control characters')
    return value


def inno_compile_path(value: str) -> str:
    """Validate compile-time Inno paths that do not expand {constants}."""
    reject_control_chars(value)
    if '"' in value:
        raise ValueError('Installer path cannot contain double quotes')
    return value


def inno_encode_version(version: str) -> str:
    parts = version.split('.')
    if len(parts) not in (3, 4) or any(not part.isdigit() for part in parts):
        raise ValueError(f'Invalid Inno Setup minimum version: {version}')
    if len(parts) == 3:
        parts.append('0')
    return ','.join(parts)


def read_pe_machine(path: Path) -> int:
    with path.open('rb') as stream:
        dos = stream.read(64)
        if len(dos) < 64 or dos[:2] != b'MZ':
            raise ValueError(f'Invalid PE header in {path.name}')
        pe_offset = struct.unpack_from('<I', dos, 0x3C)[0]
        stream.seek(pe_offset)
        pe = stream.read(6)
        if len(pe) < 6 or pe[:4] != b'PE\x00\x00':
            raise ValueError(f'Missing PE signature in {path.name}')
        return struct.unpack_from('<H', pe, 4)[0]


def validate_bundle(bundle: Path, arch: str, spec) -> None:
    if arch not in spec.windows.arches:
        raise ValueError(f'Unsupported Windows architecture: {arch}')
    expected_machine = PE_MACHINES[arch]
    for name in (
        spec.windows.app_exe,
        spec.windows.helper_exe,
        spec.windows.facade_dll,
        'flutter_windows.dll',
    ):
        binary = bundle / name
        if not binary.is_file():
            raise ValueError(f'Missing bundle file: {name}')
        actual_machine = read_pe_machine(binary)
        if actual_machine != expected_machine:
            raise ValueError(
                f'PE architecture mismatch for {name}: expected {arch} (0x{expected_machine:04x}), got 0x{actual_machine:04x}'
            )
    if not (bundle / 'data').is_dir():
        raise ValueError('Missing bundle directory: data/')
    for rel in ('data/icudtl.dat', 'data/app.so'):
        if not (bundle / rel).is_file():
            raise ValueError(f'Missing bundle file: {rel}')
    if not (bundle / 'data/flutter_assets').is_dir():
        raise ValueError('Missing bundle directory: data/flutter_assets/')
    pdbs = sorted(p.relative_to(bundle).as_posix() for p in bundle.rglob('*.pdb'))
    if pdbs:
        raise ValueError(f'Release bundle must not contain debug symbols: {", ".join(pdbs)}')


def sign_file(path: Path, sign_command: str) -> None:
    if '{file}' not in sign_command:
        raise ValueError('Sign command template must include {file}')
    raw_tokens = shlex.split(sign_command, posix=os.name != 'nt')
    tokens = []
    for token in raw_tokens:
        if os.name == 'nt' and len(token) >= 2 and token[0] == token[-1] and token[0] in ('"', "'"):
            token = token[1:-1]
        tokens.append(str(path) if token == '{file}' else token.replace('{file}', str(path)))
    if not tokens:
        raise ValueError('Empty sign command')
    subprocess.run(tokens, check=True)


def query_authenticode_thumbprint(path: Path) -> str:
    script = (
        '$sig = Get-AuthenticodeSignature -LiteralPath $env:KEEVA_VERIFY_FILE; '
        'if ($sig.Status -ne "Valid" -or -not $sig.SignerCertificate) { exit 2 }; '
        'Write-Output $sig.SignerCertificate.Thumbprint'
    )
    result = subprocess.run(
        ['powershell', '-NoProfile', '-NonInteractive', '-Command', script],
        capture_output=True,
        text=True,
        env={**os.environ, 'KEEVA_VERIFY_FILE': str(path)},
    )
    if result.returncode != 0 or not result.stdout.strip():
        raise ValueError(f'Invalid or missing Authenticode signature: {path.name}')
    return result.stdout.strip().upper()


def verify_matching_signatures(paths: list[Path], *, query_fn=query_authenticode_thumbprint) -> str:
    thumbprints = {path.name: query_fn(path) for path in paths}
    unique = set(thumbprints.values())
    if len(unique) != 1:
        raise ValueError(f'Mismatched Authenticode signer certificates across binaries: {thumbprints}')
    return next(iter(unique))


def render(bundle: Path, output: Path, arch: str, spec) -> Path:
    """Render a self-contained staging directory without executing the payload."""
    validate_bundle(bundle, arch, spec)
    if arch not in spec.windows.arches:
        raise ValueError(f'Unsupported Windows architecture: {arch}')
    if output == bundle or bundle in output.parents:
        raise ValueError('Output directory must be outside the bundle')
    messages = dict(spec.copy)
    messages.update(
        vcredist_required='请先安装 Microsoft Visual C++ 运行库，再重试。',
        manifest_write_error='无法完成安装，请重试。',
        process_check_error='无法检查应用状态，请重试。',
    )
    for text in messages.values():
        assert_no_forbidden_ui_terms(text, spec)
        reject_control_chars(text)
    desktop_flags = 'checkedonce' if spec.windows.desktop_shortcut_default else 'unchecked'
    launch_flags = (
        'nowait postinstall skipifsilent'
        if spec.windows.launch_after_install_default
        else 'nowait postinstall skipifsilent unchecked'
    )
    values = {
        'INNO_MIN_VER': inno_encode_version(spec.windows.inno_min_version),
        'INNO_MIN_VER_LABEL': spec.windows.inno_min_version,
        'APP_ID': spec.windows.app_id, 'APP_NAME': spec.app_name,
        'APP_EXE': spec.windows.app_exe, 'HELPER_EXE': spec.windows.helper_exe,
        'VERSION': spec.version_short, 'BUILD_NUMBER': spec.build_number,
        'ARCH': arch, 'ARCHITECTURE': 'x64compatible' if arch == 'x64' else 'arm64',
        'VC_ARCH': arch.upper(), 'VC_URL': f'https://aka.ms/vs/17/release/vc_redist.{arch}.exe',
        'OUTPUT_DIR': inno_compile_path(str(output)),
        'OUTPUT_BASENAME': f'{spec.app_name}-{spec.version_short}-{arch}-setup',
        'BUNDLE_DIR': inno_compile_path(str(bundle)),
        'URI_REGISTRY': spec.windows.uri_registry_subkey,
        'CHROME_REGISTRY': spec.windows.chrome_registry_subkey,
        'MANIFEST_FILENAME': spec.windows.chrome_manifest_filename,
        'DESKTOP_TASK_FLAGS': desktop_flags,
        'LAUNCH_RUN_FLAGS': launch_flags,
        'CUSTOM_MESSAGES': '\n'.join(f'{key}={value}' for key, value in messages.items()),
        'HOST_JSON': json.dumps(spec.host_id).replace("'", "''"),
        'NAME_JSON': json.dumps(spec.app_name).replace("'", "''"),
        'ORIGIN_JSON': json.dumps(spec.chrome_extension_origin).replace("'", "''"),
    }
    for placeholder, key in (
        ('INSTALL_TITLE', 'install_title'),
        ('UNINSTALL_TITLE', 'uninstall_title'), ('SCOPE_TITLE', 'windows_scope_title'),
        ('SCOPE_ALL', 'windows_scope_all'), ('SCOPE_ALL_HINT', 'windows_scope_all_hint'),
        ('SCOPE_USER', 'windows_scope_user'), ('SCOPE_USER_HINT', 'windows_scope_user_hint'),
        ('OPTIONS_TITLE', 'windows_options_title'), ('DONE_TITLE', 'windows_done_title'),
        ('KEEP_VAULTS', 'uninstall_keep_vaults'),
    ):
        values[placeholder] = messages[key]
    text = re.sub(r'@([A-Z_]+)@', lambda match: values[match[1]], TEMPLATE.read_text(encoding='utf-8'))
    staging = output / 'staging'
    staging.mkdir(parents=True, exist_ok=True)
    generate_windows_assets(staging, spec)
    write_manifest_atomic(staging / spec.windows.chrome_manifest_filename, spec, PREVIEW_HELPER)
    script = staging / 'keeva.iss'
    script.write_text(text, encoding='utf-8-sig', newline='\n')
    return script


def find_iscc(explicit: str | None) -> str:
    candidates = (explicit,) if explicit is not None else ('ISCC.exe', 'iscc')
    for candidate in candidates:
        found = shutil.which(candidate)
        if found and Path(found).is_file() and os.access(found, os.X_OK):
            return found
    raise ValueError('Inno Setup compiler not found or not executable; use --iscc or --render-only')


def main(argv=None) -> int:
    spec = load_spec()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--arch', required=True, choices=spec.windows.arches)
    parser.add_argument('--bundle-dir', required=True, type=Path)
    parser.add_argument('--output-dir', required=True, type=Path)
    parser.add_argument('--render-only', action='store_true')
    parser.add_argument('--iscc')
    parser.add_argument('--sign-command', default=os.environ.get('KEEVA_WINDOWS_SIGN_COMMAND') or None)
    parser.add_argument('--skip-signature-verify', action='store_true')
    args = parser.parse_args(argv)
    try:
        bundle, output = args.bundle_dir.resolve(), args.output_dir.resolve()
        compiler = None if args.render_only else find_iscc(args.iscc)
        artifact = output / f'{spec.app_name}-{spec.version_short}-{args.arch}-setup.exe'
        if compiler is not None and artifact.exists():
            raise ValueError('Installer output already exists; use a fresh output directory')
        script = render(bundle, output, args.arch, spec)
        if compiler is not None:
            signed_targets = [
                bundle / spec.windows.app_exe,
                bundle / spec.windows.helper_exe,
                bundle / spec.windows.facade_dll,
            ]
            if args.sign_command:
                for target in signed_targets:
                    sign_file(target, args.sign_command)
            subprocess.run([compiler, str(script)], check=True)
            if not artifact.is_file() or artifact.stat().st_size == 0:
                raise ValueError('Inno Setup did not produce the expected installer')
            if args.sign_command:
                sign_file(artifact, args.sign_command)
                if os.name == 'nt' and not args.skip_signature_verify:
                    verify_matching_signatures([*signed_targets, artifact])
            write_sha256sums([artifact], output / 'SHA256SUMS.txt')
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f'Windows packaging failed: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
