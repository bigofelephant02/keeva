"""Guard externally built synthetic verification artifacts against stale reuse."""
import contextlib
import hashlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock

import verify_recycle as verifier
from legacy_swift_sources import LEGACY_WRITE_TARGET


class NativeArtifactTests(unittest.TestCase):
    def fixture(self, folder):
        root = Path(folder)
        for name in ['Cargo.toml', 'Cargo.lock', 'vendor/keepass/Cargo.toml',
                     'crates/vault_native/include/keeplune.h', 'crates/vault_native/src/lib.rs']:
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b'synthetic verification input\n')
            os.utime(path, ns=(1_000_000_000, 1_000_000_000))
        archive = root / LEGACY_WRITE_TARGET / 'release/libvault_native.a'
        archive.parent.mkdir(parents=True)
        archive.write_bytes(b'synthetic archive bytes only')
        os.utime(archive, ns=(2_000_000_000, 2_000_000_000))
        return root, archive

    def test_reuse_requires_verified_hash_before_any_tool_runs(self):
        for arguments in [
            ['--reuse-native-build'],
            ['--reuse-native-build', '--native-archive-sha256', 'invalid'],
            ['--native-archive-sha256', '0' * 64],
        ]:
            with self.subTest(arguments=arguments), mock.patch('sys.argv', ['verify_recycle.py', *arguments]), \
                    mock.patch.object(verifier, 'checked') as tool, contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as result:
                    verifier.main()
                self.assertEqual(result.exception.code, 2)
                tool.assert_not_called()

    def test_wrong_archive_hash_and_missing_archive_are_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            root, archive = self.fixture(folder)
            with mock.patch.object(verifier, 'ROOT', root):
                with self.assertRaisesRegex(RuntimeError, 'verified build hash'):
                    verifier.native_build_record(archive, '0' * 64)
                archive.unlink()
                with self.assertRaisesRegex(RuntimeError, 'archive is missing'):
                    verifier.native_build_record(archive, '0' * 64)

    def test_verified_archive_reports_identity_and_actual_source_fingerprint(self):
        with tempfile.TemporaryDirectory() as folder:
            root, archive = self.fixture(folder)
            expected = hashlib.sha256(archive.read_bytes()).hexdigest()
            with mock.patch.object(verifier, 'ROOT', root):
                result = verifier.native_build_record(archive, expected)
                self.assertEqual(result['archive_sha256'], expected)
                self.assertEqual(result['origin'], 'externally_verified_hash_reuse')
                self.assertEqual(result['inputs']['files'], 5)
                self.assertTrue(result['inputs']['source_not_newer_than_archive'])
                source = root / 'crates/vault_native/src/lib.rs'
                source.write_bytes(b'changed synthetic source')
                os.utime(source, ns=(1_000_000_000, 1_000_000_000))
                changed = verifier.native_build_record(archive, expected)
                self.assertNotEqual(changed['inputs']['source_sha256'], result['inputs']['source_sha256'])

    def test_source_modified_after_archive_is_refused_even_with_matching_archive_hash(self):
        with tempfile.TemporaryDirectory() as folder:
            root, archive = self.fixture(folder)
            source = root / 'crates/vault_native/src/lib.rs'
            os.utime(source, ns=(3_000_000_000, 3_000_000_000))
            with mock.patch.object(verifier, 'ROOT', root):
                with self.assertRaisesRegex(RuntimeError, 'predates Rust/header inputs'):
                    verifier.native_build_record(archive, hashlib.sha256(archive.read_bytes()).hexdigest())


if __name__ == '__main__':
    unittest.main()
