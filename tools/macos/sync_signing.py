"""Sync KEELUNE_MACOS_SIGN_IDENTITY from .signing.env into LocalSigning.xcconfig."""
import argparse
import os
from pathlib import Path

PLACEHOLDERS = {
    'CHANGE_ME',
    'YOUR_CERT_NAME_HERE',
    'YOUR_MACOS_SIGN_IDENTITY_HERE',
}


def parse_env_value(env_file: Path, key: str) -> str:
    if not env_file.is_file():
        return ''
    value = ''
    for raw_line in env_file.read_text(encoding='utf-8').splitlines():
        line = raw_line.strip()
        if not line or line.startswith('#'):
            continue
        if '=' not in line:
            continue
        k, raw_v = line.split('=', 1)
        if k.strip() != key:
            continue
        v = raw_v.strip()
        if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
            v = v[1:-1]
        value = v.strip()
    return value


def resolve_identity(env_file: Path) -> str:
    raw = os.getenv('KEELUNE_MACOS_SIGN_IDENTITY', '').strip()
    if not raw or raw in PLACEHOLDERS:
        raw = parse_env_value(env_file, 'KEELUNE_MACOS_SIGN_IDENTITY')
    if not raw or raw in PLACEHOLDERS:
        return ''
    if any(ch in raw for ch in ('\n', '\r', '\0', '$')) or any(ord(ch) < 32 for ch in raw):
        raise SystemExit('KEELUNE_MACOS_SIGN_IDENTITY contains invalid control characters or $.')
    return raw


def sync(env_file: Path, output: Path) -> None:
    identity = resolve_identity(env_file)
    if not identity:
        output.unlink(missing_ok=True)
        return
    desired = (
        '// Auto-generated from .signing.env by tools/macos/sync_signing.py (git-ignored).\n'
        'CODE_SIGN_STYLE = Manual\n'
        'DEVELOPMENT_TEAM =\n'
        f'CODE_SIGN_IDENTITY = {identity}\n'
    )
    if output.is_file() and output.read_text(encoding='utf-8') == desired:
        os.chmod(output, 0o600)
        return
    output.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'w', encoding='utf-8') as stream:
        stream.write(desired)
    os.chmod(output, 0o600)


if __name__ == '__main__':
    root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--env-file', type=Path, default=root / '.signing.env')
    parser.add_argument(
        '--output',
        type=Path,
        default=root / 'app/macos/Runner/Configs/LocalSigning.xcconfig',
    )
    args = parser.parse_args()
    sync(args.env_file, args.output)
