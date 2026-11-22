"""The complete gate must not report success after a failed or omitted stage."""
import contextlib
import io
import unittest
from unittest import mock

import verify_first_principle as gate


class CompleteGateTests(unittest.TestCase):
    def test_success_requires_behavior_and_gate_self_tests(self):
        output = io.StringIO()
        with mock.patch.object(gate.subprocess, "run", return_value=mock.Mock(returncode=0)) as run, contextlib.redirect_stdout(output):
            gate.main()
        arguments = [call.args[0][1:] for call in run.call_args_list]
        self.assertIn(["scripts/check_first_principle.py"], arguments)
        self.assertIn(["scripts/verify_first_principle_regressions.py", "--check"], arguments)
        self.assertEqual(arguments[-1], ["scripts/verify_first_principle_regressions.py"])
        for name in ("test_check_first_principle.py", "test_verify_first_principle_regressions.py",
                     "test_review_first_principle.py", "test_verify_first_principle.py"):
            self.assertTrue(any(args[-1] == name for args in arguments))
        self.assertIn("other-host cases remain pending", output.getvalue())

    def test_each_failed_stage_stops_the_gate_without_overall_pass(self):
        for failed in range(7):
            with self.subTest(stage=failed):
                output = io.StringIO()
                results = [mock.Mock(returncode=0)] * failed + [mock.Mock(returncode=7)]
                with mock.patch.object(gate.subprocess, "run", side_effect=results) as run, contextlib.redirect_stdout(output):
                    with self.assertRaisesRegex(SystemExit, "exit 7"):
                        gate.main()
                self.assertEqual(run.call_count, failed + 1)
                self.assertNotIn("PASS: host-applicable first-principle gate", output.getvalue())


if __name__ == "__main__":
    unittest.main()
