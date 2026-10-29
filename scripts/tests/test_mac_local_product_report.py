import copy
import errno
import importlib.util
from pathlib import Path
import unittest
import json
import tempfile
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('local_verifier', Path(__file__).resolve().parents[1] / 'verify_mac_local_product.py')
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


def report(phase):
    stages = ['private_workspace_opened', 'bookmarks_restored']
    stages += (['dirty_draft_written_locked'] if phase == 'select' else
               ['wrong_credentials_rejected', 'cold_draft_restored', 'save_committed', 'independent_native_reopen', 'revoke_regrant', 'recovery_retired'])
    return {'schema_version': 3, 'credential_mode': 'password', 'run_id': 'synthetic-run', 'phase': phase, 'passed': True,
            'synthetic_only': True, 'outside_write_denied_before_scope': True,
            'negative_probe_errno': errno.EPERM, 'observations': stages, 'last_stage': stages[-1],
            'formal_native_and_production_swift': True, 'private_container_and_persistent_source': True,
            'cold_draft_reauthentication_and_save': phase == 'restore',
            'explicit_retirement_preserves_original': phase == 'restore'}


class FormalReportTest(unittest.TestCase):
    def test_complete_phase_contracts(self):
        for phase in ['select', 'restore']:
            self.assertTrue(verifier.valid_result(report(phase), phase, 'synthetic-run'))

    def test_credential_mode_is_bound(self):
        for mode in ['password', 'combo', 'keyfile-only', 'empty-combo']:
            item = report('restore')
            item['credential_mode'] = mode
            self.assertTrue(verifier.valid_result(item, 'restore', 'synthetic-run', mode))
            self.assertFalse(verifier.valid_result(item, 'restore', 'synthetic-run', 'other'))

    def test_failed_matrix_refresh_cannot_leave_old_pass(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output = root / 'matrix-evidence.json'
            output.write_text(json.dumps({'status': 'passed'}))
            with patch.object(verifier, 'WORK', root):
                with self.assertRaises(FileNotFoundError):
                    verifier.collect_matrix(Path('unused-client'))
            self.assertEqual(json.loads(output.read_text())['status'], 'incomplete')

    def test_legacy_or_partial_cold_recovery_is_rejected(self):
        self.assertFalse(verifier.valid_result({'passed': True}, 'restore', 'synthetic-run'))
        for field, value in [('observations', []), ('native_failure_status', 5),
                             ('explicit_retirement_preserves_original', False),
                             ('cold_draft_reauthentication_and_save', False)]:
            item = copy.deepcopy(report('restore'))
            item[field] = value
            self.assertFalse(verifier.valid_result(item, 'restore', 'synthetic-run'))

    def test_independent_probe_and_identity_are_required(self):
        for field, value in [('negative_probe_errno', 0), ('negative_probe_errno', errno.ENOENT),
                             ('outside_write_denied_before_scope', None), ('run_id', 'old-run'),
                             ('phase', 'select')]:
            item = copy.deepcopy(report('restore'))
            item[field] = value
            self.assertFalse(verifier.valid_result(item, 'restore', 'synthetic-run'))


if __name__ == '__main__':
    unittest.main()
