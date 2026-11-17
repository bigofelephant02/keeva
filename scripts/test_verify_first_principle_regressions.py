import json
import tomllib
import unittest

from verify_first_principle_regressions import MANIFEST, ROOT, flutter_passes, validate


class RegressionGateTest(unittest.TestCase):
    def test_repository_matrix_is_complete(self):
        matrix = tomllib.loads(MANIFEST.read_text(encoding="utf-8"))
        self.assertEqual(list(validate(matrix, ROOT)), [])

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
            {"type": "suite", "suite": {"id": 0, "path": str(root / "test/synthetic_test.dart")}},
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
