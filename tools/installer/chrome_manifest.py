"""Build and atomically write a platform-independent Chrome host manifest."""
import json
import os
from pathlib import Path
import re
import tempfile
import unicodedata

from .spec import InstallerSpec


def validate_helper_path(path_str: str) -> str:
    """Accept POSIX or drive-qualified Windows absolute paths without traversal."""
    if not isinstance(path_str, str) or not path_str:
        raise ValueError('Expected an absolute helper path')
    if not ((path_str.startswith('/') and not path_str.startswith('//')) or re.match(r'^[A-Za-z]:[\\/]', path_str)):
        raise ValueError('Expected an absolute helper path')
    if '..' in re.split(r'[\\/]', path_str) or any(unicodedata.category(char) == 'Cc' for char in path_str):
        raise ValueError('Helper path contains traversal or control characters')
    return path_str


def build_manifest(spec: InstallerSpec, helper_path_str: str) -> dict:
    return {
        'name': spec.host_id, 'description': spec.app_name,
        'path': validate_helper_path(helper_path_str), 'type': 'stdio',
        'allowed_origins': [spec.chrome_extension_origin],
    }


def write_manifest_atomic(destination: Path, spec: InstallerSpec, helper_path_str: str) -> None:
    manifest = build_manifest(spec, helper_path_str)
    destination.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(dir=destination.parent)
    temporary = Path(name)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8', newline='\n') as stream:
            stream.write(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, 0o644)
        os.replace(temporary, destination)
    finally:
        temporary.unlink(missing_ok=True)


def verify_manifest(path: Path, spec: InstallerSpec, expected_helper_path_str: str) -> None:
    expected = build_manifest(spec, expected_helper_path_str)

    def unique_fields(pairs):
        values = dict(pairs)
        if len(values) != len(pairs):
            raise ValueError('Duplicate Chrome host manifest field')
        return values

    actual = json.loads(path.read_text(encoding='utf-8'), object_pairs_hook=unique_fields)
    if actual != expected:
        raise ValueError('Chrome host manifest differs from the installer contract')
