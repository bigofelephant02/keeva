import json
import subprocess
import tomllib
import unittest
from unittest import mock

from verify_first_principle_regressions import MANIFEST, ROOT, flutter_passes, run_cases, validate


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
        from verify_first_principle_regressions import collect
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        cases = matrix["backup_recovery"]["shared"]
        self.assertTrue(set(cases).issubset(collect(matrix)))
        matrix["backup_recovery"]["shared"] = ["R:tests::missing_backup_case"]
        self.assertTrue(any("backup_recovery.shared[0]" in error for error in validate(matrix, ROOT)))

    def test_dropped_group_or_case_or_windows_gate_is_rejected(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        del matrix["attachments"]
        del matrix["create"]["late"]
        del matrix["save_reopen"]["windows"]
        matrix["detail_actions"]["cancel"] = "R:tests::renamed_test"
        errors = list(validate(matrix, ROOT))
        self.assertEqual(len(errors), 4)
        for name in ("attachments", "create.late", "save_reopen", "detail_actions.cancel"):
            self.assertTrue(any(name in error for error in errors), errors)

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
