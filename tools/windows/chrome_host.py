"""Render and register Chrome's Windows native messaging host for local development."""
import argparse
from pathlib import Path
import sys

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.chrome_manifest import validate_helper_path, verify_manifest, write_manifest_atomic
from installer.spec import load_spec

SPEC = load_spec()
HOST = SPEC.host_id
HELPER_EXE = SPEC.windows.helper_exe
MANIFEST_FILENAME = SPEC.windows.chrome_manifest_filename
CHROME_REGISTRY_SUBKEY = SPEC.windows.chrome_registry_subkey


def _write_hkcu_registry(subkey: str, value: str) -> None:
    import winreg  # Windows-only stdlib module

    with winreg.CreateKeyEx(winreg.HKEY_CURRENT_USER, subkey, 0, winreg.KEY_SET_VALUE) as key:
        winreg.SetValueEx(key, '', 0, winreg.REG_SZ, value)


def _delete_hkcu_registry(subkey: str) -> None:
    import winreg  # Windows-only stdlib module

    try:
        winreg.DeleteKey(winreg.HKEY_CURRENT_USER, subkey)
    except FileNotFoundError:
        pass


def register(bundle_dir: Path, *, reg_writer=None) -> Path:
    bundle = bundle_dir.resolve(strict=True)
    helper = bundle / HELPER_EXE
    if not helper.is_file():
        raise SystemExit(f'Missing executable helper: {helper}')
    validate_helper_path(str(helper))
    manifest_path = bundle / MANIFEST_FILENAME
    write_manifest_atomic(manifest_path, SPEC, str(helper))
    verify_manifest(manifest_path, SPEC, str(helper))
    writer = _write_hkcu_registry if reg_writer is None else reg_writer
    writer(CHROME_REGISTRY_SUBKEY, str(manifest_path))
    return manifest_path


def unregister(*, bundle_dir: Path | None = None, reg_deleter=None) -> None:
    deleter = _delete_hkcu_registry if reg_deleter is None else reg_deleter
    deleter(CHROME_REGISTRY_SUBKEY)
    if bundle_dir is not None:
        (bundle_dir / MANIFEST_FILENAME).unlink(missing_ok=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('register').add_argument('bundle_dir', type=Path)
    unreg = commands.add_parser('unregister')
    unreg.add_argument('--bundle-dir', type=Path, default=None)
    args = parser.parse_args()
    if args.command == 'register':
        register(args.bundle_dir)
    else:
        unregister(bundle_dir=args.bundle_dir)
