import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import subprocess

SPEC = importlib.util.spec_from_file_location('release_artifact', Path(__file__).resolve().parents[1] / 'build_release_artifact.py')
release = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(release)


class RetentionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.output = release.prepare_output(self.root)

    def archive(self, version='1.2.3', build=10):
        path = self.output / f'Keeplune-{version}-{build}.zip'
        path.write_bytes(f'synthetic archive {version} {build}'.encode())
        return path

    def manifest(self, current, **changes):
        match = release.ARCHIVE_PATTERN.fullmatch(current.name)
        data = {'product': 'Keeplune', 'version': '.'.join(match.groups()[:3]), 'build': match.group(4),
                'archive': str(current.relative_to(self.root)), 'signature_verified': True,
                'sha256': hashlib.sha256(current.read_bytes()).hexdigest(), 'archive_bytes': current.stat().st_size}
        data.update(changes)
        (self.output / 'manifest.json').write_text(json.dumps(data))

    def test_retains_current_and_numeric_previous(self):
        old = [self.archive(build=b) for b in [1, 2, 9, 10]]
        current = self.archive(build=11)
        self.manifest(current)
        result = release.prune_artifacts(self.root)
        self.assertEqual(result['previous'], old[-1].name)
        self.assertTrue(current.exists())
        self.assertTrue(old[-1].exists())
        self.assertTrue(all(not p.exists() for p in old[:-1]))

    def test_version_numeric_sort_and_current_always_retained(self):
        current = self.archive('1.0.0', 1)
        lesser = self.archive('2.9.0', 99)
        newest = self.archive('2.10.0', 1)
        self.manifest(current)
        release.prune_artifacts(self.root)
        self.assertTrue(current.exists())
        self.assertTrue(newest.exists())
        self.assertFalse(lesser.exists())

    def test_foreign_symlink_database_key_and_app_untouched(self):
        current = self.archive(build=4)
        self.archive(build=3)
        self.archive(build=2)
        foreign = ['foreign.zip', 'Keeplune-1.2-1.zip', 'vault.kdbx', 'key.keyx', 'Keeplune-01.2.3-1.zip']
        for name in foreign:
            (self.output / name).write_bytes(b'untouched')
        (self.output / 'Keeplune.app').mkdir()
        link = self.output / 'Keeplune-1.2.3-1.zip'
        link.symlink_to(current)
        self.manifest(current)
        release.prune_artifacts(self.root)
        self.assertTrue(link.is_symlink())
        self.assertTrue((self.output / 'Keeplune.app').is_dir())
        for name in foreign:
            self.assertEqual((self.output / name).read_bytes(), b'untouched')

    def test_invalid_manifest_never_deletes(self):
        current = self.archive(build=4)
        self.archive(build=3)
        old = self.archive(build=2)
        invalid = [None, {'sha256': '0' * 64}, {'archive': '../outside.zip'},
                   {'archive': str(current)}, {'signature_verified': False}, {'archive_bytes': 0},
                   {'product': 'Other'}]
        for changes in invalid:
            with self.subTest(changes=changes):
                manifest = self.output / 'manifest.json'
                if changes is None:
                    manifest.unlink(missing_ok=True)
                else:
                    self.manifest(current, **changes)
                with self.assertRaises((ValueError, FileNotFoundError)):
                    release.prune_artifacts(self.root)
                self.assertTrue(old.exists())

    def test_symlink_current_or_manifest_rejected(self):
        current = self.archive(build=4)
        old = self.archive(build=2)
        self.manifest(current)
        actual = self.output / 'foreign.zip'
        current.rename(actual)
        current.symlink_to(actual)
        with self.assertRaises(ValueError):
            release.prune_artifacts(self.root)
        self.assertTrue(old.exists())
        current.unlink()
        actual.rename(current)
        manifest = self.output / 'manifest.json'
        manifest.rename(self.output / 'foreign.json')
        manifest.symlink_to(self.output / 'foreign.json')
        with self.assertRaises(ValueError):
            release.prune_artifacts(self.root)
        self.assertTrue(old.exists())
        with self.assertRaises(ValueError):
            release.prepare_output(self.root)

    def package_case(self, failure=None):
        current = self.archive(build=10)
        self.manifest(current)
        original = current.read_bytes()
        manifest_bytes = (self.output / 'manifest.json').read_bytes()
        calls = []

        def run(command, **kwargs):
            calls.append(command[0])
            if command[0] == 'codesign':
                status = 1 if failure == 'sign' and '--verify' in command else 0
                return subprocess.CompletedProcess(command, status, stdout='adhoc app-sandbox', stderr='')
            self.assertEqual(command[0], 'ditto')
            self.assertEqual(current.read_bytes(), original)
            destination = Path(command[-1])
            self.assertNotEqual(destination, current)
            self.assertEqual(destination.parent, self.output)
            destination.write_bytes(b'new synthetic archive')
            if failure == 'pack':
                raise subprocess.CalledProcessError(1, command)
            return subprocess.CompletedProcess(command, 0)

        with patch.object(release.subprocess, 'run', side_effect=run):
            if failure:
                with self.assertRaises((SystemExit, subprocess.CalledProcessError)):
                    release.package_release(self.root, self.root / 'Keeplune.app', '1.2.3', '10', 'synthetic.id')
                self.assertEqual(current.read_bytes(), original)
                self.assertEqual((self.output / 'manifest.json').read_bytes(), manifest_bytes)
            else:
                result = release.package_release(self.root, self.root / 'Keeplune.app', '1.2.3', '10', 'synthetic.id')
                self.assertEqual(current.read_bytes(), b'new synthetic archive')
                self.assertEqual(result['sha256'], hashlib.sha256(current.read_bytes()).hexdigest())
                self.assertLess(calls.index('codesign'), calls.index('ditto'))
        self.assertEqual(list(self.output.glob('.Keeplune-*')), [])

    def test_regular_current_is_atomically_rebuilt(self):
        self.package_case()

    def test_pack_failure_preserves_old_archive_and_manifest(self):
        self.package_case('pack')

    def test_sign_failure_preserves_old_archive_and_manifest(self):
        self.package_case('sign')

    def test_package_rejects_symlink_and_directory_without_subprocess(self):
        target = self.archive(build=10)
        self.manifest(target)
        original = target.read_bytes()
        target.rename(self.output / 'foreign.zip')
        target.symlink_to(self.output / 'foreign.zip')
        with patch.object(release.subprocess, 'run') as run:
            for directory in [False, True]:
                if directory:
                    target.unlink()
                    target.mkdir()
                with self.assertRaises(ValueError):
                    release.package_release(self.root, self.root / 'Keeplune.app', '1.2.3', '10', 'synthetic.id')
                run.assert_not_called()
        self.assertEqual((self.output / 'foreign.zip').read_bytes(), original)

    def test_symlink_output_rejected_before_any_mutation(self):
        self.output.rmdir()
        actual = self.root / 'external'
        actual.mkdir()
        self.output.symlink_to(actual, target_is_directory=True)
        for operation in [release.prepare_output, release.prune_artifacts]:
            with self.assertRaises(ValueError):
                operation(self.root)
        self.assertEqual(list(actual.iterdir()), [])


if __name__ == '__main__':
    unittest.main()
