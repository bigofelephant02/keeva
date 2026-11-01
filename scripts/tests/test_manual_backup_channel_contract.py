import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'verify_manual_backup_channel_contract.py'
spec = importlib.util.spec_from_file_location('manual_backup_contract', SCRIPT)
contract = importlib.util.module_from_spec(spec)
spec.loader.exec_module(contract)


class ManualBackupChannelContractTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dart = contract.DART.read_text()
        cls.swift = contract.SWIFT.read_text()

    def test_real_dart_and_native_lifecycle_match(self):
        self.assertEqual(contract.verify(self.dart, self.swift)['route_count'], 4)

    def test_original_native_cleanup_typo_is_rejected(self):
        broken = self.swift.replace('case "endManualBackupSelection":', 'case "endOutputSelection":')
        self.assertNotEqual(broken, self.swift)
        with self.assertRaisesRegex(ValueError, 'handler missing'):
            contract.verify(self.dart, broken)

    def test_dart_cleanup_typo_is_rejected(self):
        broken = self.dart.replace("'endManualBackupSelection'", "'endOutputSelection'")
        with self.assertRaisesRegex(ValueError, 'Dart platform calls'):
            contract.verify(broken, self.swift)

    def test_cleanup_ticket_payload_drift_is_rejected(self):
        broken = self.dart.replace("'ticket': ticket,", "'wrongTicket': ticket,")
        self.assertNotEqual(broken, self.dart)
        with self.assertRaisesRegex(ValueError, 'exactly its ticket'):
            contract.verify(broken, self.swift)

    def test_native_cleanup_without_owner_release_is_rejected(self):
        start = self.swift.index('case "endManualBackupSelection":')
        end = self.swift.index('case "prepareAttachmentExportScope":', start)
        broken = self.swift[:start] + self.swift[start:end].replace('manualBackupSelection = nil', '') + self.swift[end:]
        with self.assertRaisesRegex(ValueError, 'release'):
            contract.verify(self.dart, broken)

    def test_unrelated_native_route_does_not_expand_audit_scope(self):
        extra = self.swift + '\ncase "unrelatedInternalPlatformRoute": break\n'
        self.assertTrue(contract.verify(self.dart, extra)['dart_native_routes_match'])


if __name__ == '__main__':
    unittest.main()
