import importlib.util
from pathlib import Path
import plistlib
import unittest

spec = importlib.util.spec_from_file_location('signing_check', Path(__file__).resolve().parents[1] / 'check_sandbox_signing.py')
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


class EntitlementTest(unittest.TestCase):
    def test_explicit_boolean_only(self):
        for value in [True, False, 1, 'true']:
            self.assertEqual(checker.sandbox_entitlement(plistlib.dumps({'com.apple.security.app-sandbox': value})), value is True)

    def test_absent_and_malformed_are_distinct(self):
        self.assertIs(checker.sandbox_entitlement(plistlib.dumps({})), False)
        self.assertIsNone(checker.sandbox_entitlement(b'invalid'))


if __name__ == '__main__':
    unittest.main()
