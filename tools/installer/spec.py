"""Load the installer contract and verify its authoritative inputs."""
import base64
import binascii
from collections.abc import Mapping
from dataclasses import dataclass, fields
import hashlib
import json
from pathlib import Path
import re
from types import MappingProxyType

REPO_ROOT = Path(__file__).resolve().parents[2]


@dataclass(frozen=True)
class MacOSSpec:
    min_os: str
    arch: str
    install_app_path: str
    helper_rel_path: str
    system_manifest_path: str
    user_manifest_rel_path: str
    component_id: str
    product_id: str


@dataclass(frozen=True)
class WindowsSpec:
    inno_min_version: str
    arches: tuple[str, ...]
    app_exe: str
    helper_exe: str
    facade_dll: str
    uri_registry_subkey: str
    chrome_registry_subkey: str
    chrome_manifest_filename: str
    app_id: str
    desktop_shortcut_default: bool
    launch_after_install_default: bool


@dataclass(frozen=True)
class LinuxSpec:
    arches: tuple[str, ...]
    install_dir: str
    app_bin: str
    helper_bin: str
    facade_so: str
    desktop_file: str
    chrome_system_manifest_path: str
    chromium_system_manifest_path: str
    chrome_user_manifest_rel_path: str
    chromium_user_manifest_rel_path: str


@dataclass(frozen=True)
class InstallerSpec:
    app_name: str
    host_id: str
    chrome_extension_origin: str
    release_version: str
    chrome_version: str
    macos: MacOSSpec
    windows: WindowsSpec
    linux: LinuxSpec
    copy: Mapping[str, str]
    forbidden_ui_terms: tuple[str, ...]
    version_short: str
    build_number: str
    repo_root: Path


def assert_no_forbidden_ui_terms(text: str, spec: InstallerSpec) -> None:
    """Reject engineering terms in installer copy or rendered HTML."""
    folded = text.casefold()
    for term in spec.forbidden_ui_terms:
        if term.casefold() in folded:
            raise ValueError(f'Forbidden installer UI term: {term}')


def _platform_spec(record_type, data):
    if not isinstance(data, dict) or set(data) != {field.name for field in fields(record_type)}:
        raise ValueError(f'Invalid {record_type.__name__} fields')
    values = dict(data)
    for field in fields(record_type):
        value = values[field.name]
        if field.type == tuple[str, ...]:
            if not isinstance(value, list) or not value or any(type(item) is not str or not item for item in value):
                raise ValueError(f'Invalid {record_type.__name__}.{field.name}')
            values[field.name] = tuple(value)
        elif type(value) is not field.type or (field.type is str and not value):
            raise ValueError(f'Invalid {record_type.__name__}.{field.name}')
    return record_type(**values)


def load_spec(repo_root: Path = REPO_ROOT) -> InstallerSpec:
    """Read the text contract, app version and Chrome public key once."""
    repo_root = Path(repo_root)
    data = json.loads((repo_root / 'installer/spec.json').read_text(encoding='utf-8'))
    scalar_names = ('app_name', 'host_id', 'chrome_extension_origin', 'release_version')
    if not isinstance(data, dict) or set(data) != set(scalar_names) | {
        'macos', 'windows', 'linux', 'copy', 'forbidden_ui_terms',
    }:
        raise ValueError('Invalid installer spec fields')
    if any(type(data[name]) is not str or not data[name] for name in scalar_names):
        raise ValueError('Invalid installer identity')
    copy = data['copy']
    if not isinstance(copy, dict) or not copy or any(
        type(key) is not str or type(value) is not str or not value for key, value in copy.items()
    ):
        raise ValueError('Invalid installer copy')
    forbidden = data['forbidden_ui_terms']
    if not isinstance(forbidden, list) or not forbidden or any(
        type(term) is not str or not term for term in forbidden
    ):
        raise ValueError('Invalid forbidden UI terms')

    pubspec = (repo_root / 'app/pubspec.yaml').read_text(encoding='utf-8')
    versions = re.findall(r'^version[ \t]*:(.*)$', pubspec, re.MULTILINE)
    match = re.fullmatch(r'\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*', versions[0]) if len(versions) == 1 else None
    if match is None:
        raise ValueError('Expected one pubspec version: X.Y.Z+B')

    manifest = json.loads((repo_root / 'extensions/chrome/manifest.json').read_text(encoding='utf-8'))
    # 可读发布号用于产物和展示；Chrome manifest 用 X.Y.Z.N 数值形式承载自定义序号。
    release_match = re.fullmatch(
        re.escape(match[1]) + r'(?:-custom\.([1-9][0-9]*))?', data['release_version']
    )
    if release_match is None:
        raise ValueError('Expected release_version X.Y.Z or X.Y.Z-custom.N matching pubspec base')
    custom_number = release_match.group(1)
    chrome_version = f'{match[1]}.{custom_number}' if custom_number else match[1]
    manifest_version = manifest.get('version') if isinstance(manifest, dict) else None
    if manifest_version != chrome_version:
        raise ValueError(
            f'Chrome manifest version ({manifest_version!r}) differs from expected '
            f'{chrome_version!r} for release {data["release_version"]!r}'
        )
    key = manifest.get('key') if isinstance(manifest, dict) else None
    if not isinstance(key, str) or not key:
        raise ValueError('Missing Chrome extension public key')
    try:
        public_key = base64.b64decode(key, validate=True)
    except (binascii.Error, ValueError) as error:
        raise ValueError('Invalid Chrome extension public key') from error
    extension_id = ''.join(chr(ord('a') + int(char, 16)) for char in hashlib.sha256(public_key).hexdigest()[:32])
    if data['chrome_extension_origin'] != f'chrome-extension://{extension_id}/':
        raise ValueError('Chrome extension origin differs from its public key')

    spec = InstallerSpec(
        **{name: data[name] for name in scalar_names},
        chrome_version=chrome_version,
        macos=_platform_spec(MacOSSpec, data['macos']),
        windows=_platform_spec(WindowsSpec, data['windows']),
        linux=_platform_spec(LinuxSpec, data['linux']),
        copy=MappingProxyType(dict(copy)), forbidden_ui_terms=tuple(forbidden),
        version_short=match[1], build_number=match[2], repo_root=repo_root,
    )
    for text in spec.copy.values():
        assert_no_forbidden_ui_terms(text, spec)
    return spec
