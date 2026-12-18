"""Run the standalone KeePassXC suite and only publish sanitized results."""
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
CLI_ENV = 'KEEVA_KEEPASSXC_CLI'
APP_CLI = Path('/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli')
CACHE_CLI = Path.home() / '.cache/keeva/tools/keepassxc' / APP_CLI.relative_to('/Applications')
WIN_CLI_CANDIDATES = (
    Path(os.environ.get('ProgramFiles', r'C:\Program Files')) / 'KeePassXC/keepassxc-cli.exe',
    Path(os.environ.get('ProgramFiles(x86)', r'C:\Program Files (x86)')) / 'KeePassXC/keepassxc-cli.exe',
    Path(os.environ.get('LOCALAPPDATA', str(Path.home()))) / 'Programs/KeePassXC/keepassxc-cli.exe',
) if os.name == 'nt' else ()
SUMMARY = re.compile(r'test result: (ok|FAILED)\. (\d+) passed; (\d+) failed; (\d+) ignored\b')
TEST = re.compile(r'test ([a-zA-Z_][a-zA-Z_0-9:]*) \.\.\. (ok|FAILED|ignored)')


def _is_executable(path: Path) -> bool:
    if not path.is_file():
        return False
    if os.name == 'nt':
        exts = {ext.strip().lower() for ext in os.environ.get('PATHEXT', '.COM;.EXE;.BAT;.CMD').split(';') if ext.strip()}
        return path.suffix.lower() in exts
    return os.access(path, os.X_OK)


def resolve_cli():
    override = os.environ.get(CLI_ENV)
    if override is not None:
        path = Path(override)
        if not override.strip() or not _is_executable(path):
            raise RuntimeError(f'{CLI_ENV} must name an executable file')
        return path.resolve()
    found = shutil.which('keepassxc-cli')
    if found:
        return Path(found).resolve()
    for path in (APP_CLI, CACHE_CLI, *WIN_CLI_CANDIDATES):
        if _is_executable(path):
            return path.resolve()
    raise RuntimeError(f'keepassxc-cli missing. Set {CLI_ENV} to the executable')


def check_version(cli):
    try:
        result = subprocess.run([cli, '--version'], capture_output=True, timeout=15, check=True)
    except (OSError, subprocess.SubprocessError):
        raise RuntimeError('keepassxc-cli --version failed') from None
    version = re.fullmatch(rb'(?:KeePassXC )?(\d+\.\d+(?:\.\d+)?)', result.stdout.strip())
    print('KeePassXC', version[1].decode() if version else 'version unavailable', flush=True)


def summarize(result):
    passed = failed = ignored = 0
    summaries = 0
    for line in result.stdout.decode(errors='replace').splitlines():
        if test := TEST.fullmatch(line):
            print(test[1], test[2])
        if not line.startswith('test result:'):
            continue
        match = SUMMARY.match(line)
        if not match:
            raise RuntimeError('invalid test result summary')
        summaries += 1
        passed += int(match[2])
        failed += int(match[3])
        ignored += int(match[4])
        if match[1] == 'FAILED' and not int(match[3]):
            raise RuntimeError('inconsistent test result summary')
    print(f'{passed} passed, {failed} failed, {ignored} ignored')
    if result.returncode:
        raise RuntimeError(f'cargo test failed (exit {result.returncode})')
    if not summaries:
        raise RuntimeError('missing test result summary')
    if not passed or failed or ignored:
        raise RuntimeError('expected passing tests with zero failures and zero ignored tests')


def main():
    try:
        cli = resolve_cli()
        check_version(cli)
        args = shlex.split(os.environ.get('CARGO_ARGS') or os.environ.get('KEEVA_CARGO_ARGS', ''))
        cargo_bin = shutil.which('cargo') or 'cargo'
        result = subprocess.run(
            [cargo_bin, 'test', *args, '--locked', '--manifest-path', 'tests/interop/Cargo.toml',
             '--target-dir', 'target'],
            cwd=ROOT, env={**os.environ, CLI_ENV: str(cli)}, capture_output=True,
        )
        summarize(result)
    except RuntimeError as error:
        print(f'Interop failed: {error}', file=sys.stderr)
        return 1
    except (OSError, ValueError):
        print('Interop failed: check CLI, Cargo and arguments', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
