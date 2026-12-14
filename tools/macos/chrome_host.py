"""Render Chrome's fixed native host registration for a package or developer."""
import argparse
import os
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from installer.chrome_manifest import validate_helper_path, verify_manifest, write_manifest_atomic
from installer.spec import load_spec

SPEC = load_spec()
HOST = SPEC.host_id
ORIGIN = SPEC.chrome_extension_origin
HELPER = Path(SPEC.macos.helper_rel_path)
USER_MANIFEST = Path(SPEC.macos.user_manifest_rel_path)
SYSTEM_MANIFEST = Path(SPEC.macos.system_manifest_path).relative_to('/')
INSTALLED_APP = Path(SPEC.macos.install_app_path)


def write_manifest(destination, app):
    if not app.is_absolute():
        raise ValueError('Expected an absolute application path')
    write_manifest_atomic(destination, SPEC, str(app / HELPER))
    verify_manifest(destination, SPEC, str(app / HELPER))


def register(home, app):
    validate_helper_path(str(app.absolute() / HELPER))
    app = app.resolve(strict=True)
    helper = app / HELPER
    if not helper.is_file() or not os.access(helper, os.X_OK):
        raise SystemExit(f'Missing executable helper: {helper}')
    write_manifest(home / USER_MANIFEST, app)


def unregister(home):
    (home / USER_MANIFEST).unlink(missing_ok=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('register').add_argument('app', type=Path)
    commands.add_parser('unregister')
    args = parser.parse_args()
    if os.geteuid() == 0:
        parser.error('Run user registration as the Chrome user.')
    if args.command == 'register':
        register(Path.home(), args.app)
    else:
        unregister(Path.home())
