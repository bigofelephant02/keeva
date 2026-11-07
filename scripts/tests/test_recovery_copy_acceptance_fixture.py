import importlib.util
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))
spec = importlib.util.spec_from_file_location('recovery_copy_fixture', SCRIPTS / 'recovery_copy_acceptance_fixture.py')
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)


class HelperStoppedTest(unittest.TestCase):
    def assert_running_refused(self, executable):
        with patch.object(fixture.subprocess, 'run', return_value=SimpleNamespace(stdout=f'  123 {executable} --synthetic-only\n')) as process:
            with self.assertRaisesRegex(RuntimeError, 'must quit'):
                fixture.stopped()
            process.assert_called_once_with(['ps', '-axo', 'pid=,command='], check=True, capture_output=True, text=True)

    def test_fixture_workspace_helper_running_is_refused(self):
        self.assert_running_refused(fixture.WORK / 'Keelune.app/Contents/MacOS/Keelune')

    def test_dedicated_builder_helper_running_without_bundle_id_is_refused(self):
        executable = fixture.OWNED_BUILD / 'helper/Keelune.app/Contents/MacOS/Keelune'
        self.assertNotIn(fixture.BUNDLE_ID, str(executable))
        self.assert_running_refused(executable)

    def test_automatic_resume_helper_running_is_refused(self):
        self.assert_running_refused(fixture.RESUME_APP / 'Keelune.app/Contents/MacOS/Keelune')

    def test_unrelated_formal_source_and_similarly_named_workspaces_are_allowed(self):
        executables = [
            Path.home() / 'Applications/Keelune.app/Contents/MacOS/Keelune',
            fixture.ROOT / 'apps/desktop/build/macos/Build/Products/Release/Keelune.app/Contents/MacOS/Keelune',
            fixture.WORK.with_name('recovery-copy770') / 'Keelune.app/Contents/MacOS/Keelune',
            fixture.OWNED_BUILD.with_name('recovery-copy77-build-other') / 'helper/Keelune.app/Contents/MacOS/Keelune',
        ]
        with patch.object(fixture.subprocess, 'run', return_value=SimpleNamespace(stdout=''.join(f'{index + 1} {path}\n' for index, path in enumerate(executables)))):
            fixture.stopped()

    def test_explicit_bundle_id_remains_refused(self):
        self.assert_running_refused(f'/synthetic/launcher --bundle {fixture.BUNDLE_ID}')

    def test_empty_process_inventory_is_allowed(self):
        with patch.object(fixture.subprocess, 'run', return_value=SimpleNamespace(stdout='')):
            fixture.stopped()


if __name__ == '__main__':
    unittest.main()
