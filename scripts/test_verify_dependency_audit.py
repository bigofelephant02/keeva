import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import verify_dependency_audit as audit


class AuditGateTests(unittest.TestCase):
    def invoke(self, change=None, raw=None, returncode=0):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "Cargo.lock").write_text("synthetic lock")
            tool = root / "audit"
            tool.touch()
            report = {"database": {"advisory-count": 1, "last-commit": "abc"},
                      "settings": {"ignore": [], "target_arch": [], "target_os": [], "severity": None},
                      "vulnerabilities": {"count": 0, "list": []}, "warnings": {}}
            if change:
                change(report)
            command = ["check", "--cargo-audit", str(tool), "--database", str(root),
                       "--output", str(root / "out")]
            def output(args, **kwargs):
                if args[-1] == "--version":
                    return "cargo-audit synthetic"
                return "" if args[-1] == "--porcelain" else "abc"
            result = subprocess.CompletedProcess([], returncode,
                                                 json.dumps(report).encode() if raw is None else raw, b"")
            with patch.object(audit, "ROOT", root), patch.object(audit, "LOCKS", ("Cargo.lock",)), \
                 patch("sys.argv", command), patch.object(audit.subprocess, "run", return_value=result), \
                 patch.object(audit.subprocess, "check_output", side_effect=output):
                with self.assertRaises(SystemExit) as caught:
                    audit.main()
                return caught.exception.code

    def test_clean_report_passes(self):
        self.assertEqual(self.invoke(), 0)

    def test_vulnerability_rejected_even_with_zero_process_exit(self):
        self.assertEqual(self.invoke(lambda d: d["vulnerabilities"].update(count=1, list=[{}])), 1)

    def test_yanked_dependency_rejected(self):
        self.assertEqual(self.invoke(lambda d: d["warnings"].update(yanked=[{}])), 1)

    def test_ignored_advisory_rejected(self):
        self.assertEqual(self.invoke(lambda d: d["settings"].update(ignore=["synthetic"])), 1)

    def test_missing_database_provenance_rejected(self):
        self.assertEqual(self.invoke(lambda d: d["database"].update({"last-commit": None})), 1)

    def test_scanner_failure_rejected_even_with_clean_report(self):
        self.assertEqual(self.invoke(returncode=1), 1)

    def test_empty_output_cannot_pass(self):
        with self.assertRaises(json.JSONDecodeError):
            self.invoke(raw=b"")


if __name__ == "__main__":
    unittest.main()
