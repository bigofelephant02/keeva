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
spec = importlib.util.spec_from_file_location('save_stage_verifier', scripts/'verify_mac_save_stage.py')
verifier = importlib.util.module_from_spec(spec)
with patch.object(sys, 'path', [str(scripts), *sys.path]):
    spec.loader.exec_module(verifier)


class SaveStageReportTest(unittest.TestCase):
    def test_signal_requires_exact_stage_run_mode_probe_and_pid(self):
        saved = {'run_id': 'run', 'credential_mode': 'password', 'save_stage': 5}
        report = {'schema_version': 1, 'event': 'save_stage_checkpoint', **saved, 'pid': 12345,
                  'outside_write_denied_before_scope': True, 'negative_probe_errno': errno.EPERM,
                  'observations': list(verifier.STAGES)}
        self.assertTrue(verifier.valid_checkpoint(report, saved))
        for key, wrong in [('event', 'durable_draft_checkpoint'), ('save_stage', 4), ('save_stage', True),
                           ('pid', True), ('pid', 1), ('run_id', 'other'), ('credential_mode', 'combo'),
                           ('negative_probe_errno', 0), ('observations', []), ('outside_write_denied_before_scope', False)]:
            bad = copy.deepcopy(report); bad[key] = wrong
            self.assertFalse(verifier.valid_checkpoint(bad, saved), (key, wrong))

    def test_published_recovery_cannot_be_replaced_by_resaving_a_draft(self):
        saved = {'run_id': 'run', 'credential_mode': 'password', 'save_stage': 5}
        stages = ['private_workspace_opened', 'namespace_recovered', 'current_file_bookmark_renewed', 'bookmarks_restored',
                  'wrong_credentials_rejected', 'published_value_authenticated', 'already_saved_draft_identified', 'published_draft_retired_without_rewrite']
        report = {'schema_version': 3, **saved, 'phase': 'restore', 'passed': True, 'synthetic_only': True,
                  'outside_write_denied_before_scope': True, 'negative_probe_errno': errno.EPERM,
                  'observations': stages, 'last_stage': stages[-1], 'formal_native_and_production_swift': True,
                  'private_container_and_persistent_source': True}
        self.assertTrue(verifier.valid_restore(report, saved))
        bad = copy.deepcopy(report); bad['observations'][-1] = 'save_committed'
        self.assertFalse(verifier.valid_restore(bad, saved))
        saved['save_stage'] = 0; report['save_stage'] = 0
        self.assertFalse(verifier.valid_restore(report, saved))

    def test_explicit_restore_requires_reconciliation_after_bookmarks_and_before_auth_result(self):
        saved = {'run_id': 'run', 'credential_mode': 'password', 'save_stage': 4}
        stages = ['private_workspace_opened', 'current_file_bookmark_renewed', 'bookmarks_restored',
                  'namespace_recovered_by_explicit_restore', 'wrong_credentials_rejected', 'cold_draft_restored',
                  'save_committed', 'independent_native_reopen', 'revoke_regrant', 'recovery_retired']
        report = {'schema_version': 3, **saved, 'phase': 'restore', 'passed': True, 'synthetic_only': True,
                  'outside_write_denied_before_scope': True, 'negative_probe_errno': errno.EPERM,
                  'observations': stages, 'last_stage': stages[-1], 'formal_native_and_production_swift': True,
                  'private_container_and_persistent_source': True}
        self.assertTrue(verifier.valid_restore(report, saved))
        bad = copy.deepcopy(report)
        bad['observations'][2], bad['observations'][3] = bad['observations'][3], bad['observations'][2]
        self.assertFalse(verifier.valid_restore(bad, saved))
        bad = copy.deepcopy(report); bad['native_failure_status'] = 14
        self.assertFalse(verifier.valid_restore(bad, saved))

    def test_failed_matrix_refresh_clears_old_pass(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary); output = root/'matrix-password.json'
            output.write_text(json.dumps({'status': 'passed'}))
            with patch.object(verifier.base, 'WORK', root):
                with self.assertRaises(FileNotFoundError): verifier.matrix(Path('unused'), 'password')
            self.assertEqual(json.loads(output.read_text())['status'], 'incomplete')

    def test_failed_case_refresh_clears_old_pass(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary); output = root/'evidence-password-0.json'
            output.write_text(json.dumps({'status': 'passed'}))
            with patch.object(verifier.base, 'WORK', root), patch.object(verifier.base, 'state', return_value={
                'credential_mode': 'password', 'save_stage': 0}), patch.object(verifier, 'verified_case', side_effect=RuntimeError):
                with self.assertRaises(RuntimeError): verifier.collect(Path('unused'))
            self.assertEqual(json.loads(output.read_text())['status'], 'incomplete')


if __name__ == '__main__': unittest.main()
