"""Render and register Chrome/Chromium's Linux native messaging host for local development."""
import argparse
import os
from pathlib import Path
import sys

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.chrome_manifest import validate_helper_path, verify_manifest, write_manifest_atomic
from installer.spec import load_spec

SPEC = load_spec()
HELPER_BIN = SPEC.linux.helper_bin
CHROME_USER_MANIFEST = Path(SPEC.linux.chrome_user_manifest_rel_path)
CHROMIUM_USER_MANIFEST = Path(SPEC.linux.chromium_user_manifest_rel_path)


def register(bundle_dir: Path, *, home: Path | None = None) -> tuple[Path, Path]:
    base_home = Path.home() if home is None else home
    bundle = bundle_dir.resolve(strict=True)
    helper = bundle / HELPER_BIN
    if not helper.is_file() or not os.access(helper, os.X_OK):
        raise SystemExit(f'Missing executable helper: {helper}')
    validate_helper_path(str(helper))
    outputs = []
    for rel in (CHROME_USER_MANIFEST, CHROMIUM_USER_MANIFEST):
        manifest_path = base_home / rel
        write_manifest_atomic(manifest_path, SPEC, str(helper))
        verify_manifest(manifest_path, SPEC, str(helper))
        outputs.append(manifest_path)
    return outputs[0], outputs[1]


def unregister(*, home: Path | None = None) -> None:
    base_home = Path.home() if home is None else home
    for rel in (CHROME_USER_MANIFEST, CHROMIUM_USER_MANIFEST):
        (base_home / rel).unlink(missing_ok=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('register').add_argument('bundle_dir', type=Path)
    commands.add_parser('unregister')
    args = parser.parse_args()
    if os.geteuid() == 0:
        parser.error('Run user registration as the Chrome user.')
    if args.command == 'register':
        register(args.bundle_dir)
    else:
        unregister()
