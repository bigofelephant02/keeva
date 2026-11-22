import json
import subprocess
import tomllib
import unittest
from unittest import mock

from verify_first_principle_regressions import MANIFEST, ROOT, collect, flutter_passes, run_cases, validate


class RegressionGateTest(unittest.TestCase):
    def test_rust_diagnostics_use_a_separate_stream_from_execution_receipts(self):
        case = "R:probe::case"
        result = mock.Mock(returncode=0, stdout="test probe::case ... ok\n", stderr="fixed diagnostic phase\n")
        with mock.patch("verify_first_principle_regressions.subprocess.run", return_value=result) as run:
            passed, failures = run_cases({case})
        self.assertEqual(run.call_args.kwargs["stderr"], subprocess.PIPE)
        self.assertEqual(passed, {case})
        self.assertEqual(failures, [])

    def test_flutter_runner_uses_resolved_windows_batch_entry(self):
        case = "F:synthetic_test.dart#exact test"
        with mock.patch("verify_first_principle_regressions.shutil.which", return_value=r"C:\Pub Cache\bin\fvm.bat"), mock.patch("verify_first_principle_regressions.subprocess.run", return_value=mock.Mock(returncode=0, stdout="")) as run:
            passed, failures = run_cases({case})
        self.assertEqual(run.call_args.args[0][0], r"C:\Pub Cache\bin\fvm.bat")
        self.assertEqual(passed, set())
        self.assertEqual(failures, [])

    def test_repository_matrix_is_complete(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        self.assertEqual(list(validate(matrix, ROOT)), [])

    def test_shared_backup_regressions_are_validated_and_collected(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        cases = matrix["backup_recovery"]["shared"]
        self.assertTrue(set(cases).issubset(collect(matrix)))
        matrix["backup_recovery"]["shared"] = ["R:tests::missing_backup_case"]
        self.assertTrue(any("backup_recovery.shared[0]" in error for error in validate(matrix, ROOT)))

    def test_shared_flutter_regression_requires_its_own_suite_receipt(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        case = "F:editing_test.dart#recycle save retry persists the accepted revision without replay"
        self.assertIn(case, matrix["recycle_organization"]["shared"])
        self.assertIn(case, collect(matrix))
        root = ROOT / "apps/desktop"
        name = case.split("#", 1)[1]
        events = [
            {"type": "suite", "suite": {"id": 1, "path": str(root / "test/other_test.dart")}},
            {"type": "testStart", "test": {"id": 2, "suiteID": 1, "name": name}},
            {"type": "testDone", "testID": 2, "result": "success", "skipped": False, "hidden": False},
        ]
        self.assertEqual(flutter_passes("\n".join(map(json.dumps, events)), {case}, root), set())
        events[0]["suite"]["path"] = str(root / "test/editing_test.dart")
        self.assertEqual(flutter_passes("\n".join(map(json.dumps, events)), {case}, root), {case})

    def test_macos_quick_unlock_regressions_are_collected_on_macos_only(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        cases = set(matrix["quick_unlock"]["macos"])
        self.assertTrue(cases)
        with mock.patch("verify_first_principle_regressions.sys.platform", "darwin"):
            self.assertTrue(cases.issubset(collect(matrix)))
        with mock.patch("verify_first_principle_regressions.sys.platform", "linux"):
            self.assertTrue(cases.isdisjoint(collect(matrix)))

    def test_dropped_group_or_case_or_windows_gate_is_rejected(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        del matrix["attachments"]
        del matrix["create"]["late"]
        del matrix["save_reopen"]["windows"]
        del matrix["quick_unlock"]["macos"]
        matrix["detail_actions"]["cancel"] = "R:tests::renamed_test"
        errors = list(validate(matrix, ROOT))
        self.assertEqual(len(errors), 5)
        for name in ("attachments", "create.late", "save_reopen", "quick_unlock", "detail_actions.cancel"):
            self.assertTrue(any(name in error for error in errors), errors)

    def test_host_only_case_cannot_replace_a_required_baseline_phase(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        matrix["open_recent"]["late"] = matrix["open_recent"]["windows"][0]
        matrix["quick_unlock"]["failure"] = matrix["quick_unlock"]["macos"][0]
        errors = list(validate(matrix, ROOT))
        self.assertEqual(len(errors), 2, errors)
        self.assertTrue(any("open_recent.late" in error for error in errors))
        self.assertTrue(any("quick_unlock.failure" in error for error in errors))

    def test_unix_exception_does_not_make_another_phase_host_only(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        unix_case = matrix["attachments"]["failure"]
        self.assertTrue(unix_case.startswith("U:"))
        matrix["attachments"]["late"] = unix_case
        errors = list(validate(matrix, ROOT))
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("attachments.late", errors[0])

    def test_skipped_flutter_case_does_not_count_as_executed(self):
        root = ROOT / "apps/desktop"
        case = "F:synthetic_test.dart#exact test"
        events = [
            {"type": "suite", "suite": {"id": 0, "path": (root / "test/synthetic_test.dart").as_posix()}},
            {"type": "testStart", "test": {"id": 1, "suiteID": 0, "name": "exact test"}},
            {"type": "testDone", "testID": 1, "result": "success", "skipped": True, "hidden": False},
        ]
        def output():
            return "\n".join(map(json.dumps, events))

        self.assertEqual(flutter_passes(output(), {case}, root), set())
        events[-1]["skipped"] = False
        self.assertEqual(flutter_passes(output(), {case}, root), {case})


if __name__ == "__main__":
    unittest.main()
