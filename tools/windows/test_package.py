"""Validate staged Windows installer contracts without installing the payload."""
import argparse
import json
from pathlib import Path
import re
import struct
import sys

from PIL import Image

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.checksums import verify_sha256sums
from installer.chrome_manifest import build_manifest, verify_manifest
from installer.spec import assert_no_forbidden_ui_terms, load_spec
from windows.package import PREVIEW_HELPER


def sections(text: str) -> dict[str, list[str]]:
    result = {}
    current = None
    for line in text.splitlines():
        if re.fullmatch(r'\[\w+\]', line):
            current = line[1:-1]
            result[current] = []
        elif current and line.strip() and not line.lstrip().startswith(';'):
            result[current].append(line)
    return result


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def check_package(staging: Path, arch: str, output: Path | None = None) -> None:
    """Check native safety guards, branding, manifest preview and release hashes."""
    spec = load_spec()
    require(arch in spec.windows.arches, 'Unsupported Windows architecture')
    text = (staging / 'keeva.iss').read_text(encoding='utf-8-sig')
    require(not re.search(r'@[A-Z_]+@', text), 'Unrendered installer placeholder')
    require('@VERSION@' not in text and '@ARCH@' not in text, 'Unrendered version or architecture')
    require(text.startswith('#if VER < EncodeVer(6,6,0,0)\n'), 'Missing Inno 6.6 version guard')
    require('#error' in text.split('[Setup]')[0], 'Missing compiler version rejection')
    parts = sections(text)
    setup = dict(line.split('=', 1) for line in parts['Setup'])
    architecture = 'x64compatible' if arch == 'x64' else 'arm64'
    expected = {
        'AppId': spec.windows.app_id, 'AppName': spec.app_name,
        'AppVersion': spec.version_short,
        'VersionInfoVersion': f'{spec.version_short}.{spec.build_number}',
        'DefaultDirName': rf'{{autopf}}\{spec.app_name}', 'PrivilegesRequired': 'lowest',
        'PrivilegesRequiredOverridesAllowed': 'dialog commandline',
        'ArchitecturesAllowed': architecture, 'ArchitecturesInstallIn64BitMode': architecture,
        'WizardStyle': 'modern dynamic', 'CloseApplications': 'no', 'RestartApplications': 'no',
        'UsePreviousAppDir': 'yes', 'UsePreviousTasks': 'yes', 'UsePreviousPrivileges': 'yes',
        'WizardImageFile': 'wizard-light-100.bmp,wizard-light-200.bmp',
        'WizardImageFileDynamicDark': 'wizard-dark-100.bmp,wizard-dark-200.bmp',
        'WizardSmallImageFile': 'wizard-small-light-100.bmp,wizard-small-light-200.bmp',
        'WizardSmallImageFileDynamicDark': 'wizard-small-dark-100.bmp,wizard-small-dark-200.bmp',
    }
    for key, value in expected.items():
        require(setup.get(key) == value, f'Installer setup contract: {key}')
    custom = dict(line.split('=', 1) for line in parts['CustomMessages'])
    for key, value in spec.copy.items():
        require(custom.get(key) == value, f'Installer copy differs from spec: {key}')
    for value in custom.values():
        assert_no_forbidden_ui_terms(value, spec)
    assert_no_forbidden_ui_terms('\n'.join(parts['Messages']), spec)
    require('WelcomeLabel2=' in parts['Messages'], 'Welcome subtitle must be empty')
    require(parts['Tasks'] == [
        'Name: "desktopicon"; Description: "{cm:windows_shortcut_label}"; Flags: unchecked',
    ], 'Desktop shortcut must be the sole, unchecked task')
    require(parts['Run'] == [
        'Filename: "{app}\\Keeva.exe"; Description: "{cm:windows_launch_label}"; Flags: nowait postinstall skipifsilent unchecked',
    ], 'Launch must be optional and unchecked')
    require(len(parts['Files']) == 1 and '; DestDir: "{app}";' in parts['Files'][0]
            and '\\*";' in parts['Files'][0]
            and f'Excludes: "{spec.windows.chrome_manifest_filename}";' in parts['Files'][0]
            and parts['Files'][0].endswith('Flags: ignoreversion recursesubdirs createallsubdirs'),
            'All runtime files must install together without a prebuilt host manifest')
    registry = parts['Registry']
    require(len(registry) == 4 and all(line.startswith('Root: HKA;') for line in registry),
            'Registry must use only the selected scope in its 64-bit install mode')
    for snippet in (
        f'Subkey: "{spec.windows.uri_registry_subkey}";',
        'ValueName: "URL Protocol"; ValueData: ""',
        f'Subkey: "{spec.windows.uri_registry_subkey}\\shell\\open\\command";',
        'ValueData: """{app}\\Keeva.exe"" ""%1"""',
        f'Subkey: "{spec.windows.chrome_registry_subkey}";',
        f'ValueData: "{{app}}\\{spec.windows.chrome_manifest_filename}"; Flags: uninsdeletekey',
    ):
        require(any(snippet in line for line in registry), f'Registry contract missing: {snippet}')
    require('uninsdeletekey' in registry[0] and 'uninsdeletekey' in registry[-1],
            'Owned association keys must be removed on uninstall')
    require(parts['UninstallDelete'] == [
        f'Type: files; Name: "{{app}}\\{spec.windows.chrome_manifest_filename}"',
    ], 'Uninstall must delete only the owned host manifest')
    require('InstallDelete' not in parts, 'Unexpected installation deletion')
    require(f'ConfirmUninstall={spec.copy["uninstall_title"]}？%n%n{spec.copy["uninstall_keep_vaults"]}'
            in parts['Messages'], 'Missing vault retention notice at uninstall confirmation')
    code = '\n'.join(parts['Code'])
    require(f'{spec.version_short} · {arch}' not in '\n'.join(parts['Messages'])
            and f'{spec.version_short} · {arch}' not in code,
            'Version and architecture must not appear in installer copy')
    for snippet in (
        'function MoveFileEx(ExistingFile, NewFile: String; Flags: Cardinal): LongBool;',
        'OppositeRoot := HKCU64', 'OppositeRoot := HKLM64;',
        f"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{spec.windows.app_id}_is1",
        "RegKeyExists(OppositeRoot,", 'function InitializeSetup: Boolean;',
        'if CrossScopeExists then begin', "CustomMessage('cross_scope_error')",
        f"WHERE Name = ''{spec.windows.app_exe}'' OR Name = ''{spec.windows.helper_exe}''",
        "RaiseException(CustomMessage('process_check_error'))",
        "CustomMessage('conflict_title')", "CustomMessage('conflict_message')", 'MB_RETRYCANCEL',
        'function PrepareToInstall(var NeedsRestart: Boolean): String;',
        'function InitializeUninstall: Boolean;', 'CurUninstallStep = usUninstall',
        'if not WaitForKeevaExit then\n      Abort;',
        'CustomizeButton.Anchors := WizardForm.NextButton.Anchors;',
        'IsUpgrade := RegKeyExists(', 'Customize := False;',
        "WizardForm.FinishedHeadingLabel.Caption := CustomMessage('upgrade_done_title');",
        "RegQueryDWordValue(HKLM64,",
        f"SOFTWARE\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\{arch.upper()}",
        "'Installed', Installed) and (Installed = 1)",
        f'https://aka.ms/vs/17/release/vc_redist.{arch}.exe',
        'if CurStep = ssPostInstall then begin',
        f"JsonEscape(ExpandConstant('{{app}}\\{spec.windows.helper_exe}'))",
        'SaveStringsToUTF8FileWithoutBOM(Temporary, Lines, False)',
        "Format('%.4x', [Ord(Value[I])])",
        'MoveFileEx(Temporary, Destination, 9)', "MoveFileExW@kernel32.dll stdcall",
        'finally\n      DeleteFile(Temporary);',
        f'"name":"{spec.host_id}"', f'"allowed_origins":["{spec.chrome_extension_origin}"]',
    ):
        require(snippet in code, f'Installer safety contract missing: {snippet}')
    require(not re.search(r'(?i)taskkill|TerminateProcess|Stop-Process|DelTree|RegDelete|Exec\(', code),
            'Installer must not kill processes or delete external state')
    initialize = code.split('function InitializeSetup: Boolean;', 1)[1].split('function HasVCRuntime', 1)[0]
    require('Result := False;' in initialize and 'Exit;' in initialize and 'Result := WaitForKeevaExit;' in initialize,
            'InitializeSetup must reject cross-scope installs and running applications')
    prepare = code.split('function PrepareToInstall', 1)[1].split('function JsonEscape', 1)[0]
    require('if CrossScopeExists then' in prepare and 'else if not WaitForKeevaExit then' in prepare
            and 'else if not HasVCRuntime then' in prepare, 'Pre-install guards must run again before writing files')
    uninstall = code.split('function InitializeUninstall: Boolean;', 1)[1].split('procedure CustomizeClick', 1)[0]
    require('Result := WaitForKeevaExit;' in uninstall and 'if not WaitForKeevaExit then' in uninstall,
            'Uninstall must check conflicts before confirmation and before removing files')
    require(not any(line.lstrip().startswith(('#', '[')) for line in parts['Code']),
            'Inno Setup [Code] lines must not start with # or [ (ISPP/section parser treats them as directives/headers)')
    require('function JsonEscape' in code and "Result := Result + '\\\\'" in code
            and "Result := Result + '\\u'" in code, 'Manifest helper path requires JSON escaping')
    manifest = re.search(
        r"Lines\[0\] := '((?:[^']|'')*)' \+\s*"
        r"JsonEscape\(ExpandConstant\('\{app\}\\KeevaNativeMessagingHost\.exe'\)\) \+\s*"
        r"'((?:[^']|'')*)';", code,
    )
    require(manifest is not None, 'Missing runtime manifest expression')
    prefix, suffix = (value.replace("''", "'") for value in manifest.groups())
    require(json.loads(prefix + json.dumps(PREVIEW_HELPER, ensure_ascii=False)[1:-1] + suffix)
            == build_manifest(spec, PREVIEW_HELPER), 'Runtime manifest differs from its synthetic preview')
    expected_bmps = set()
    for theme in ('light', 'dark'):
        for scale in (100, 200):
            for prefix, size in (('wizard', (164, 314)), ('wizard-small', (55, 55))):
                name = f'{prefix}-{theme}-{scale}.bmp'
                expected_bmps.add(name)
                path = staging / name
                with Image.open(path) as image:
                    require(image.size == tuple(n * scale // 100 for n in size)
                            and image.mode == 'RGB' and image.format == 'BMP', f'Invalid branding bitmap: {name}')
                require(struct.unpack_from('<H', path.read_bytes(), 28)[0] == 24, f'Bitmap must be 24-bit: {name}')
    require({path.name for path in staging.glob('*.bmp')} == expected_bmps, 'Expected exactly eight branding BMPs')
    verify_manifest(staging / spec.windows.chrome_manifest_filename, spec, PREVIEW_HELPER)
    output = staging.parent if output is None else output
    artifacts = sorted(path.name for path in output.glob('*.exe'))
    sums = output / 'SHA256SUMS.txt'
    if artifacts or sums.exists():
        require(artifacts == [f'Keeva-{spec.version_short}-{arch}-setup.exe'], 'Unexpected release artifacts')
        require(verify_sha256sums(sums, output) == artifacts, 'Release checksum coverage differs from artifacts')


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--staging-dir', required=True, type=Path)
    parser.add_argument('--output-dir', type=Path)
    parser.add_argument('--arch', required=True, choices=load_spec().windows.arches)
    args = parser.parse_args(argv)
    try:
        check_package(args.staging_dir, args.arch, args.output_dir)
    except (OSError, ValueError, KeyError) as error:
        print(f'Windows installer validation failed: {error}', file=sys.stderr)
        return 1
    print('Verified Windows installer contracts, branding, manifest and available release checksums.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
