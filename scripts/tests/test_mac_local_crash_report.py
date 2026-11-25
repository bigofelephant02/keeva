import copy
import errno
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

scripts = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('crash_verifier', scripts / 'macos_system' / 'verify_mac_local_crash.py')
verifier = importlib.util.module_from_spec(spec)
with patch.object(sys, 'path', [str(scripts), *sys.path]):
    spec.loader.exec_module(verifier)


class CrashCheckpointTest(unittest.TestCase):
    def setUp(self):
        self.saved = {'run_id': 'synthetic-run', 'credential_mode': 'password'}
        self.report = {'schema_version': 1, 'event': 'durable_draft_checkpoint', 'run_id': 'synthetic-run',
                       'credential_mode': 'password', 'pid': 12345,
                       'outside_write_denied_before_scope': True, 'negative_probe_errno': errno.EPERM,
                       'observations': list(verifier.CHECKPOINT_STAGES)}

    def test_checkpoint_is_not_a_normal_completion_report(self):
        self.assertTrue(verifier.valid_checkpoint(self.report, self.saved))
        self.assertFalse(verifier.valid_checkpoint({'passed': True, 'phase': 'select'}, self.saved))

    def test_wrong_run_mode_pid_probe_or_stage_cannot_authorize_signal(self):
        for field, value in [('run_id', 'old-run'), ('credential_mode', 'combo'), ('pid', 1), ('pid', True),
                             ('negative_probe_errno', 0), ('outside_write_denied_before_scope', False),
                             ('observations', []), ('event', 'normal_exit')]:
            report = copy.deepcopy(self.report); report[field] = value
            self.assertFalse(verifier.valid_checkpoint(report, self.saved))

    def test_failed_matrix_refresh_clears_old_pass(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary); output = root / 'crash-matrix-evidence.json'
            output.write_text(json.dumps({'status': 'passed'}))
            with patch.object(verifier.base, 'WORK', root):
                with self.assertRaises(FileNotFoundError):
                    verifier.matrix(Path('unused-client'))
            self.assertEqual(json.loads(output.read_text())['status'], 'incomplete')


if __name__ == '__main__':
    unittest.main()
