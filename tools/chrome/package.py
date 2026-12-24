"""Package runtime files for the Chrome extension with compiled Noise WASM."""
import argparse
import base64
import binascii
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import zipfile

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.checksums import verify_sha256sums, write_sha256sums
from installer.spec import load_spec

EXCLUDED_DIRS = {'test', 'wasm', '__pycache__', '.git'}
EXCLUDED_FILES = {'crypto/build.py', '.DS_Store', '.gitignore'}
EXCLUDED_SUFFIXES = {'.py', '.rs', '.toml', '.lock', '.md'}
FIXED_ZIP_DATE_TIME = (2026, 1, 1, 0, 0, 0)
WASM_MAGIC = b'\x00asm'


def _manifest_referenced_paths(manifest: dict[str, object]) -> set[str]:
    referenced: set[str] = {'manifest.json', 'crypto/noise.wasm'}
    background = manifest.get('background')
    if isinstance(background, dict):
        worker = background.get('service_worker')
        if isinstance(worker, str) and worker:
            referenced.add(worker)
    action = manifest.get('action')
    if isinstance(action, dict):
        popup = action.get('default_popup')
        if isinstance(popup, str) and popup:
            referenced.add(popup)
        default_icon = action.get('default_icon')
        if isinstance(default_icon, str) and default_icon:
            referenced.add(default_icon)
        elif isinstance(default_icon, dict):
            referenced.update(v for v in default_icon.values() if isinstance(v, str) and v)
    icons = manifest.get('icons')
    if isinstance(icons, dict):
        referenced.update(v for v in icons.values() if isinstance(v, str) and v)
    content_scripts = manifest.get('content_scripts')
    if isinstance(content_scripts, list):
        for entry in content_scripts:
            if not isinstance(entry, dict):
                continue
            for field in ('js', 'css'):
                items = entry.get(field)
                if isinstance(items, list):
                    referenced.update(v for v in items if isinstance(v, str) and v)
    return referenced


def _collect_runtime_files(extension_dir: Path) -> dict[str, Path]:
    files: dict[str, Path] = {}
    for path in sorted(extension_dir.rglob('*')):
        if not path.is_file():
            continue
        rel = path.relative_to(extension_dir)
        if any(part in EXCLUDED_DIRS for part in rel.parts[:-1]):
            continue
        rel_posix = rel.as_posix()
        if rel_posix in EXCLUDED_FILES or path.name in {'.DS_Store', '.gitignore'}:
            continue
        if path.suffix in EXCLUDED_SUFFIXES or path.name.endswith('.test.mjs'):
            continue
        files[rel_posix] = path
    return files


def _validate_extension_origin(manifest: dict[str, object], expected_origin: str) -> None:
    key = manifest.get('key')
    if not isinstance(key, str) or not key:
        raise ValueError('Missing Chrome extension public key in manifest.json')
    try:
        public_key = base64.b64decode(key, validate=True)
    except (binascii.Error, ValueError) as error:
        raise ValueError('Invalid Chrome extension public key in manifest.json') from error
    extension_id = ''.join(
        chr(ord('a') + int(char, 16)) for char in hashlib.sha256(public_key).hexdigest()[:32]
    )
    if expected_origin != f'chrome-extension://{extension_id}/':
        raise ValueError('Chrome extension origin in manifest.json differs from installer/spec.json')


def package(
    extension_dir: Path,
    output_dir: Path,
    *,
    skip_build: bool = False,
    repo_root: Path | None = None,
) -> Path:
    resolved_root = (
        Path(repo_root).resolve()
        if repo_root is not None
        else Path(__file__).resolve().parents[2]
    )
    spec = load_spec(resolved_root)
    ext_dir = extension_dir.resolve(strict=True)
    out_dir = output_dir.resolve()
    manifest_path = ext_dir / 'manifest.json'
    if not manifest_path.is_file():
        raise ValueError(f'Missing manifest.json in {ext_dir}')
    manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
    if not isinstance(manifest, dict):
        raise ValueError('Invalid manifest.json structure')
    if manifest.get('version') != spec.chrome_version:
        raise ValueError(
            f"manifest.json version ({manifest.get('version')!r}) differs from "
            f'installer spec ({spec.chrome_version!r})'
        )
    _validate_extension_origin(manifest, spec.chrome_extension_origin)

    if not skip_build:
        build_script = ext_dir / 'crypto' / 'build.py'
        if not build_script.is_file():
            raise ValueError(f'Missing Chrome WASM build script: {build_script}')
        subprocess.run([sys.executable, '-B', str(build_script)], check=True)

    wasm_path = ext_dir / 'crypto' / 'noise.wasm'
    if not wasm_path.is_file():
        raise ValueError('Missing compiled crypto/noise.wasm')
    wasm_bytes = wasm_path.read_bytes()
    if len(wasm_bytes) == 0 or not wasm_bytes.startswith(WASM_MAGIC):
        raise ValueError('Invalid crypto/noise.wasm: expected non-empty WASM binary')

    runtime_files = _collect_runtime_files(ext_dir)
    missing = sorted(_manifest_referenced_paths(manifest) - set(runtime_files))
    if missing:
        raise ValueError(f"Missing manifest-referenced extension files: {', '.join(missing)}")

    artifact = out_dir / f'{spec.app_name}-{spec.release_version}-chrome-extension.zip'
    if artifact.exists():
        raise ValueError('Chrome extension archive already exists; use a fresh output directory')

    out_dir.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(artifact, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
        for rel_posix in sorted(runtime_files):
            info = zipfile.ZipInfo(rel_posix, date_time=FIXED_ZIP_DATE_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o100644 << 16
            archive.writestr(info, runtime_files[rel_posix].read_bytes())

    sums_path = write_sha256sums((artifact,), out_dir / 'SHA256SUMS.txt')
    verify_sha256sums(sums_path, out_dir)
    return artifact


def main(argv=None) -> int:
    default_ext = Path(__file__).resolve().parents[2] / 'extensions' / 'chrome'
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--extension-dir', type=Path, default=default_ext)
    parser.add_argument('--output-dir', required=True, type=Path)
    parser.add_argument('--skip-build', action='store_true')
    args = parser.parse_args(argv)
    try:
        artifact = package(args.extension_dir, args.output_dir, skip_build=args.skip_build)
    except (OSError, ValueError, json.JSONDecodeError, subprocess.CalledProcessError) as error:
        print(f'Chrome extension packaging failed: {error}', file=sys.stderr)
        return 1
    print(artifact)
    return 0


if __name__ == '__main__':
    sys.exit(main())
