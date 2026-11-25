"""Reject historical or incomplete reports as real sandbox acceptance."""
import copy
import errno
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('core_save_verifier', Path(__file__).resolve().parents[1] / 'macos_system' / 'verify_mac_core_save.py')
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


class ReportContractTest(unittest.TestCase):
    def setUp(self):
        self.report = {
            'schema_version': 2, 'run_id': 'synthetic-run', 'phase': 'select',
            'passed': True, 'outside_write_denied_before_grant': True,
            'negative_probe_errno': errno.EACCES,
            'scoped_core_edit_commit_backup_reopen': True,
            'synchronous_revoke_dirty_preserving_regrant': True,
            'observations': ['bookmark_scope_opened', 'scoped_commit_and_backup_verified',
                             'revocation_observed', 'dirty_regrant_committed', 'reopen_and_lock_verified'],
            'last_stage': 'reopen_and_lock_verified', 'failure_line': None,
        }

    def accepts(self, report):
        return verifier.valid_result(report, 'select', 'synthetic-run')

    def test_complete_observed_report(self):
        self.assertTrue(self.accepts(self.report))
        self.report['negative_probe_errno'] = errno.EPERM
        self.assertTrue(self.accepts(self.report))

    def test_legacy_collapsed_flags_are_not_evidence(self):
        self.assertFalse(self.accepts({'passed': True, 'outside_write_denied_before_grant': True}))

    def test_unobserved_or_allowed_probe_fails_even_after_success(self):
        for denied, code in [(None, None), (False, 0), (True, errno.ENOENT), (True, True)]:
            report = copy.deepcopy(self.report)
            report.update(outside_write_denied_before_grant=denied, negative_probe_errno=code)
            self.assertFalse(self.accepts(report))

    def test_run_and_phase_are_bound(self):
        for field, value in [('run_id', 'another-run'), ('phase', 'restore'), ('schema_version', 1)]:
            report = copy.deepcopy(self.report)
            report[field] = value
            self.assertFalse(self.accepts(report))

    def test_partial_exercise_does_not_pass(self):
        for field, value in [('observations', []), ('observations', [None]),
                             ('failure_line', 42), ('passed', False),
                             ('scoped_core_edit_commit_backup_reopen', False),
                             ('synchronous_revoke_dirty_preserving_regrant', False)]:
            report = copy.deepcopy(self.report)
            report[field] = value
            self.assertFalse(self.accepts(report))


if __name__ == '__main__':
    unittest.main()
