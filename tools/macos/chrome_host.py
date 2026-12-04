"""Render Chrome's fixed native host registration for a package or developer."""
import argparse
import json
import os
from pathlib import Path
import tempfile
import unicodedata

HOST = 'tech.taicheng.keelune'
ORIGIN = 'chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/'
HELPER = Path('Contents/Helpers/KeeluneNativeMessagingHost')
USER_MANIFEST = Path('Library/Application Support/Google/Chrome/NativeMessagingHosts') / f'{HOST}.json'
SYSTEM_MANIFEST = Path('Library/Google/Chrome/NativeMessagingHosts') / f'{HOST}.json'
INSTALLED_APP = Path('/Applications/Keelune.app')


def write_manifest(destination, app):
    if not app.is_absolute() or '..' in app.parts or any(unicodedata.category(char) == 'Cc' for char in str(app)):
        raise ValueError('Expected an absolute application path without control characters or ..')
    manifest = {'name': HOST, 'description': 'Keelune', 'path': str(app / HELPER),
                'type': 'stdio', 'allowed_origins': [ORIGIN]}
    destination.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(dir=destination.parent)
    temporary = Path(name)
    try:
        with os.fdopen(fd, 'w') as out:
            out.write(json.dumps(manifest, indent=2) + '\n')
            os.fchmod(out.fileno(), 0o644)
        temporary.replace(destination)
    finally:
        temporary.unlink(missing_ok=True)


def register(home, app):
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
