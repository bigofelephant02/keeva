"""Read .env and .signing.env, prompt for macOS .p12 password, and sync GitHub Actions secrets."""
import argparse
import base64
import getpass
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys

REPO_ROOT = Path(__file__).resolve().parents[1]
PLACEHOLDER_RE = re.compile(r'^(?:CHANGE_ME|YOUR_[A-Z0-9_]+_HERE)$')
REQUIRED_SECRET_KEYS = (
    'MACOS_SIGN_P12_BASE64',
    'MACOS_SIGN_P12_PASSWORD',
    'KEEVA_MACOS_SIGN_IDENTITY',
    'ANDROID_KEYSTORE_BASE64',
    'KEEVA_ANDROID_STORE_PASSWORD',
    'KEEVA_ANDROID_KEY_ALIAS',
    'KEEVA_ANDROID_KEY_PASSWORD',
)
OPTIONAL_VARIABLE_KEYS = ('KEEVA_DROPBOX_CLIENT_ID',)


def is_placeholder(value: str) -> bool:
    return bool(PLACEHOLDER_RE.fullmatch(value))


def parse_env_file(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not path.is_file():
        return values
    for raw_line in path.read_text(encoding='utf-8').splitlines():
        line = raw_line.strip()
        if not line or line.startswith('#') or '=' not in line:
            continue
        key, raw_value = line.split('=', 1)
        key = key.strip()
        value = raw_value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
            value = value[1:-1]
        value = value.strip()
        if key and value and not is_placeholder(value):
            values[key] = value
    return values


def load_local_config(repo_root: Path = REPO_ROOT) -> dict[str, str]:
    merged: dict[str, str] = {}
    for source in (repo_root / '.env', repo_root / '.signing.env'):
        merged.update(parse_env_file(source))
    return merged


def expand_file_path(raw: str) -> Path:
    return Path(raw).expanduser().resolve()


def parse_github_repo(remote_url: str) -> str:
    url = remote_url.strip()
    patterns = (
        r'^git@github\.com:([^/]+/[^/]+?)(?:\.git)?$',
        r'^ssh://git@github\.com/([^/]+/[^/]+?)(?:\.git)?$',
        r'^https?://github\.com/([^/]+/[^/]+?)(?:\.git)?/?$',
    )
    for pattern in patterns:
        match = re.fullmatch(pattern, url)
        if match:
            return match.group(1)
    raise ValueError(f'Unable to parse GitHub owner/repo from origin URL: {url}')


def detect_repo(repo_root: Path) -> str:
    result = subprocess.run(
        ['git', 'remote', 'get-url', 'origin'],
        cwd=repo_root,
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0 or not result.stdout.strip():
        raise ValueError('Failed to detect origin remote URL')
    return parse_github_repo(result.stdout)


def parse_subject_cn(subject_output: str) -> str | None:
    line = ''
    for candidate in subject_output.splitlines():
        if candidate.strip().lower().startswith('subject'):
            line = candidate.strip()
            break
    if not line:
        return None
    body = re.sub(r'^subject\s*=\s*', '', line, flags=re.IGNORECASE)
    match = re.search(r'(?:^|[,/])\s*CN\s*=\s*([^,/]+)', body)
    return match.group(1).strip() if match else None


def has_code_signing_eku(cert_text: str) -> bool:
    lines = cert_text.splitlines()
    for idx, line in enumerate(lines):
        if 'extended key usage' in line.lower():
            if 'code signing' in line.lower():
                return True
            if idx + 1 < len(lines) and 'code signing' in lines[idx + 1].lower():
                return True
    return False


def inspect_macos_p12(p12_path: Path, password: str) -> str:
    openssl = '/usr/bin/openssl' if Path('/usr/bin/openssl').is_file() else shutil.which('openssl')
    if not openssl:
        raise ValueError('openssl not found')
    env = {**os.environ, '_P12_PASS': password}
    extract = subprocess.run(
        [openssl, 'pkcs12', '-in', str(p12_path), '-clcerts', '-nokeys', '-passin', 'env:_P12_PASS'],
        env=env,
        capture_output=True,
        check=False,
    )
    if extract.returncode != 0:
        extract = subprocess.run(
            [
                openssl,
                'pkcs12',
                '-legacy',
                '-in',
                str(p12_path),
                '-clcerts',
                '-nokeys',
                '-passin',
                'env:_P12_PASS',
            ],
            env=env,
            capture_output=True,
            check=False,
        )
    if extract.returncode != 0 or not extract.stdout:
        raise ValueError('Failed to open macOS .p12 certificate; check file path and password')
    x509 = subprocess.run(
        [openssl, 'x509', '-noout', '-subject', '-nameopt', 'utf8,sep_comma_plus', '-text'],
        input=extract.stdout,
        capture_output=True,
        check=False,
    )
    if x509.returncode != 0:
        raise ValueError('Failed to inspect X.509 certificate inside macOS .p12')
    text = x509.stdout.decode('utf-8', errors='replace')
    if not has_code_signing_eku(text):
        raise ValueError('macOS .p12 certificate is missing Extended Key Usage: Code Signing')
    cn = parse_subject_cn(text)
    if not cn:
        raise ValueError('Unable to extract CN from macOS .p12 certificate subject')
    return cn


def validate_android_keystore(jks_path: Path, store_password: str, alias: str) -> bool:
    keytool = shutil.which('keytool')
    if not keytool:
        print('INFO    keytool not found; skipped Android keystore verification')
        return False
    env = {**os.environ, '_JKS_PASS': store_password}
    result = subprocess.run(
        [keytool, '-list', '-keystore', str(jks_path), '-alias', alias, '-storepass:env', '_JKS_PASS'],
        env=env,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        raise ValueError('Failed to verify Android .jks keystore; check file path, password, and alias')
    return True


def encode_file_base64(path: Path) -> str:
    return base64.b64encode(path.read_bytes()).decode('ascii')


def resolve_macos_p12_path() -> Path:
    raw = input('macOS .p12 path: ').strip()
    if not raw:
        raise ValueError('macOS .p12 path cannot be empty')
    candidate = Path(raw).expanduser()
    if not candidate.is_file() and len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in ('"', "'"):
        candidate = Path(raw[1:-1]).expanduser()
    if not candidate.is_file() and os.name != 'nt':
        try:
            tokens = shlex.split(raw, posix=True)
        except ValueError:
            tokens = []
        if len(tokens) == 1:
            candidate = Path(tokens[0]).expanduser()
    path = candidate.resolve()
    if not path.is_file():
        raise ValueError(f'macOS .p12 file not found: {path.name}')
    return path


def resolve_payload(
    config: dict[str, str],
    *,
    validate_certs: bool = True,
) -> tuple[dict[str, str], dict[str, str], dict[str, str]]:
    """Return (secrets, variables, metadata) without logging any secret value."""
    p12_path = resolve_macos_p12_path()

    missing = [
        key
        for key in (
            'KEEVA_ANDROID_STORE_FILE',
            'KEEVA_ANDROID_STORE_PASSWORD',
            'KEEVA_ANDROID_KEY_ALIAS',
            'KEEVA_ANDROID_KEY_PASSWORD',
        )
        if not config.get(key)
    ]
    if missing:
        raise ValueError(f"Missing required Android keys in .signing.env: {', '.join(missing)}")

    jks_path = expand_file_path(config['KEEVA_ANDROID_STORE_FILE'])
    if not jks_path.is_file():
        raise ValueError(f'Android .jks file not found: {jks_path.name}')

    p12_password = getpass.getpass('macOS .p12 password: ')
    if not p12_password:
        raise ValueError('macOS .p12 password cannot be empty')

    macos_identity = config.get('KEEVA_MACOS_SIGN_IDENTITY', '')
    if validate_certs:
        cert_cn = inspect_macos_p12(p12_path, p12_password)
        if macos_identity and macos_identity != cert_cn:
            raise ValueError(
                'KEEVA_MACOS_SIGN_IDENTITY does not match the CN in the macOS .p12 certificate'
            )
        macos_identity = cert_cn
        validate_android_keystore(
            jks_path,
            config['KEEVA_ANDROID_STORE_PASSWORD'],
            config['KEEVA_ANDROID_KEY_ALIAS'],
        )
    elif not macos_identity:
        raise ValueError('Missing KEEVA_MACOS_SIGN_IDENTITY in .signing.env')

    p12_b64 = encode_file_base64(p12_path)
    jks_b64 = encode_file_base64(jks_path)

    secrets = {
        'MACOS_SIGN_P12_BASE64': p12_b64,
        'MACOS_SIGN_P12_PASSWORD': p12_password,
        'KEEVA_MACOS_SIGN_IDENTITY': macos_identity,
        'ANDROID_KEYSTORE_BASE64': jks_b64,
        'KEEVA_ANDROID_STORE_PASSWORD': config['KEEVA_ANDROID_STORE_PASSWORD'],
        'KEEVA_ANDROID_KEY_ALIAS': config['KEEVA_ANDROID_KEY_ALIAS'],
        'KEEVA_ANDROID_KEY_PASSWORD': config['KEEVA_ANDROID_KEY_PASSWORD'],
    }
    metadata = {
        'MACOS_SIGN_P12_BASE64': f'{p12_path.name} ({len(p12_b64)} base64 chars)',
        'MACOS_SIGN_P12_PASSWORD': f'{len(p12_password)} chars',
        'KEEVA_MACOS_SIGN_IDENTITY': f'{len(macos_identity)} chars',
        'ANDROID_KEYSTORE_BASE64': f'{jks_path.name} ({len(jks_b64)} base64 chars)',
        'KEEVA_ANDROID_STORE_PASSWORD': f'{len(secrets["KEEVA_ANDROID_STORE_PASSWORD"])} chars',
        'KEEVA_ANDROID_KEY_ALIAS': f'{len(secrets["KEEVA_ANDROID_KEY_ALIAS"])} chars',
        'KEEVA_ANDROID_KEY_PASSWORD': f'{len(secrets["KEEVA_ANDROID_KEY_PASSWORD"])} chars',
    }
    variables: dict[str, str] = {}
    for key in OPTIONAL_VARIABLE_KEYS:
        value = config.get(key, '')
        if value:
            variables[key] = value
            metadata[key] = f'{len(value)} chars'
    return secrets, variables, metadata


def ensure_gh_authenticated() -> str:
    gh_bin = shutil.which('gh')
    if not gh_bin:
        raise ValueError('gh CLI not found on PATH; install GitHub CLI and run gh auth login')
    status = subprocess.run([gh_bin, 'auth', 'status'], capture_output=True, check=False)
    if status.returncode != 0:
        raise ValueError('gh CLI is not authenticated; run gh auth login first')
    return gh_bin


def sync_to_github(
    repo: str,
    secrets: dict[str, str],
    variables: dict[str, str],
    metadata: dict[str, str],
    *,
    dry_run: bool = False,
) -> None:
    gh_bin = '' if dry_run else ensure_gh_authenticated()
    for name in REQUIRED_SECRET_KEYS:
        if dry_run:
            print(f'DRY-RUN secret    {name} ({metadata[name]}) -> {repo}')
            continue
        result = subprocess.run(
            [gh_bin, 'secret', 'set', name, '--repo', repo],
            input=secrets[name],
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode != 0:
            raise ValueError(f'gh secret set {name} failed (exit {result.returncode})')
        print(f'SET     secret    {name} ({metadata[name]}) -> {repo}')

    for name in OPTIONAL_VARIABLE_KEYS:
        if name not in variables:
            print(f'SKIP    variable  {name}')
            continue
        if dry_run:
            print(f'DRY-RUN variable  {name} ({metadata[name]}) -> {repo}')
            continue
        result = subprocess.run(
            [gh_bin, 'variable', 'set', name, '--repo', repo],
            input=variables[name],
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode != 0:
            raise ValueError(f'gh variable set {name} failed (exit {result.returncode})')
        print(f'SET     variable  {name} ({metadata[name]}) -> {repo}')


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dry-run', action='store_true')
    args = parser.parse_args(argv)
    try:
        config = load_local_config(repo_root=REPO_ROOT)
        repo = detect_repo(REPO_ROOT)
        secrets, variables, metadata = resolve_payload(config)
        sync_to_github(repo, secrets, variables, metadata, dry_run=args.dry_run)
    except (OSError, ValueError) as error:
        print(f'GitHub secrets sync failed: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
