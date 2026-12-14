"""Strict SHA-256 manifests for installer release artifacts."""
from collections.abc import Iterable
import hashlib
from pathlib import Path
import re
import unicodedata


def sha256_file(path: Path) -> str:
    if not path.is_file():
        raise ValueError(f'Expected a checksum file: {path.name}')
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def _validate_basename(name: str) -> None:
    if not name or '..' in name or '/' in name or '\\' in name or name == '.' or any(
        unicodedata.category(char) == 'Cc' for char in name
    ):
        raise ValueError('Expected a checksum basename without traversal or control characters')


def write_sha256sums(paths: Iterable[Path], output_path: Path) -> Path:
    files = sorted(paths, key=lambda path: path.name)
    if not files:
        raise ValueError('Empty checksum manifest')
    names = set()
    lines = []
    for path in files:
        _validate_basename(path.name)
        if path.name in names:
            raise ValueError(f'Duplicate checksum basename: {path.name}')
        names.add(path.name)
        lines.append(f'{sha256_file(path)}  {path.name}\n')
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(''.join(lines), encoding='utf-8', newline='\n')
    return output_path


def verify_sha256sums(sums_path: Path, base_dir: Path) -> list[str]:
    with sums_path.open(encoding='utf-8', newline='') as stream:
        content = stream.read()
    if not content:
        raise ValueError('Empty checksum manifest')
    verified = []
    names = set()
    base = base_dir.resolve()
    for line in content.splitlines(keepends=True):
        match = re.fullmatch(r'([0-9a-f]{64})  ([^\r\n]+)\n', line)
        if match is None:
            raise ValueError('Malformed SHA-256 checksum line')
        digest, name = match.groups()
        _validate_basename(name)
        if name in names:
            raise ValueError(f'Duplicate checksum basename: {name}')
        names.add(name)
        path = base / name
        if path.resolve().parent != base:
            raise ValueError('Checksum file escapes the artifact directory')
        if sha256_file(path) != digest:
            raise ValueError(f'SHA-256 mismatch: {name}')
        verified.append(name)
    return verified
