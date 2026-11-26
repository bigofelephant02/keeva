"""Reject mixed-source macOS builds and invalidate only interrupted Dart assembly."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

SOURCE_PATHS = (
    'Cargo.toml', 'Cargo.lock', 'rust-toolchain.toml', '.flutter-version', '.gitignore',
    'flutter_rust_bridge.yaml', '.cargo', 'config', 'crates', 'vendor', 'native/apple',
    'apps/desktop/lib', 'apps/desktop/macos', 'apps/desktop/branding',
    'apps/desktop/assets', 'apps/desktop/pubspec.yaml', 'apps/desktop/pubspec.lock',
    'scripts/run_macos.py', 'scripts/macos_build_environment.py',
    'scripts/macos_chrome_autofill.py', 'apps/chrome',
    'scripts/macos_build_source_guard.py',
)


def source_snapshot(root):
    names = subprocess.check_output(
        ['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard',
         '--', *SOURCE_PATHS], cwd=root).split(b'\0')
    result = {}
    for raw in sorted(set(names) - {b''}):
        name = os.fsdecode(raw)
        path = root / name
        if not path.exists():
            result[name] = None
            continue
        if path.is_symlink() or not path.is_file():
            raise RuntimeError('Build source inventory contains a non-regular file')
        before = path.stat()
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        after = path.stat()
        stamp = lambda s: (s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns)
        if stamp(before) != stamp(after):
            raise RuntimeError('Source changed while capturing build inputs; freeze edits and retry')
        result[name] = [digest, *stamp(after)]
    return result


class MacosBuildSourceGuard:
    def __init__(self, root):
        self.root = Path(root).resolve()
        self.directory = self.root / 'target/build-state'
        self.marker = self.directory / 'macos-incomplete.json'
        self.snapshot = None
        self.lock = None

    def __enter__(self):
        if self.directory.resolve() != self.root / 'target/build-state':
            raise RuntimeError('Build state must remain inside the workspace')
        self.directory.mkdir(parents=True, exist_ok=True)
        self.lock = os.open(self.directory / 'macos.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        try:
            fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            if self.marker.exists() or self.marker.is_symlink():
                if self.marker.is_symlink():
                    raise RuntimeError('Build marker must not be a symlink')
                cache = self.root / 'apps/desktop/.dart_tool/flutter_build'
                if cache.is_symlink() or cache.parent.is_symlink():
                    raise RuntimeError('Dart assembly cache must not use symlinks')
                if cache.exists():
                    shutil.rmtree(cache)
            temporary = self.directory / 'macos-release-source.tmp'
            if temporary.is_symlink():
                raise RuntimeError('Build proof temporary file must not be a symlink')
            temporary.unlink(missing_ok=True)
            self.marker.write_text(json.dumps({'incomplete': True}) + '\n')
            return self
        except BaseException:
            os.close(self.lock)
            self.lock = None
            raise

    def capture(self):
        # Capture after pub get has updated generated dependency registration.
        self.snapshot = source_snapshot(self.root)

    def verify(self):
        if self.snapshot is None or source_snapshot(self.root) != self.snapshot:
            raise RuntimeError('Sources changed during the build; artifact rejected. Freeze edits and rebuild; interrupted Dart assembly will be refreshed automatically.')

    def finish(self):
        self.verify()
        raw = json.dumps(self.snapshot, sort_keys=True).encode()
        proof = {'source_sha256': hashlib.sha256(raw).hexdigest(),
                 'source_file_count': len(self.snapshot), 'inputs_unchanged': True}
        output = self.directory / 'macos-release-source.json'
        if output.is_symlink():
            raise RuntimeError('Build proof must not be a symlink')
        temporary = self.directory / 'macos-release-source.tmp'
        with temporary.open('x') as file:
            file.write(json.dumps(proof, indent=2) + '\n')
        temporary.replace(output)
        self.marker.unlink()

    def __exit__(self, *_):
        if self.lock is not None:
            os.close(self.lock)
            self.lock = None
