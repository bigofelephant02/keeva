import copy
import errno
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('native_enospc', Path(__file__).resolve().parents[1] / 'macos_system' / 'verify_mac_native_enospc.py')
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


def report():
    return {'schema_version': 1, 'run_id': 'synthetic-run', 'passed': True, 'synthetic_only': True,
            'outside_write_denied_before_scope': True, 'negative_probe_errno': errno.EPERM,
            'filler_errno': errno.ENOSPC, 'native_save_failure_status': 14,
            'volume_bytes': 64 * 1024 * 1024, 'observations': list(verifier.STAGES), 'failure_line': None}


class DiskFullReportTest(unittest.TestCase):
    def test_complete_report(self):
        self.assertTrue(verifier.valid_report(report(), 'synthetic-run'))

    def test_filler_failure_alone_is_not_native_save_evidence(self):
        for field, value in [('native_save_failure_status', None), ('native_save_failure_status', 0),
                             ('native_save_failure_status', 1), ('observations', verifier.STAGES[:2]),
                             ('passed', False), ('failure_line', 42)]:
            item = copy.deepcopy(report()); item[field] = value
            self.assertFalse(verifier.valid_report(item, 'synthetic-run'))

    def test_real_scope_and_bounded_volume_required(self):
        for field, value in [('volume_bytes', 1024**4), ('volume_bytes', 0),
                             ('outside_write_denied_before_scope', False), ('negative_probe_errno', 0),
                             ('filler_errno', errno.EIO), ('run_id', 'another-run')]:
            item = copy.deepcopy(report()); item[field] = value
            self.assertFalse(verifier.valid_report(item, 'synthetic-run'))

    def test_attachment_may_belong_to_either_fixture_entry(self):
        for owner in ['synthetic-sandbox-enospc', 'Synthetic resource entry']:
            model = ET.fromstring('<KeePassFile><Root><Group><Entry><String><Key>Title</Key><Value/></String><Binary><Key>synthetic.bin</Key></Binary></Entry></Group></Root></KeePassFile>')
            model.find('.//Value').text = owner
            self.assertEqual(verifier.attachment_owner(model), owner)

    def test_missing_or_ambiguous_attachment_owner_is_rejected(self):
        model = ET.fromstring('<KeePassFile><Root><Group/></Root></KeePassFile>')
        with self.assertRaises(SystemExit):
            verifier.attachment_owner(model)
        for _ in range(2):
            entry = ET.SubElement(model.find('Root/Group'), 'Entry')
            ET.SubElement(ET.SubElement(entry, 'String'), 'Key').text = 'Title'
            ET.SubElement(entry.find('String'), 'Value').text = 'Synthetic resource entry'
            ET.SubElement(ET.SubElement(entry, 'Binary'), 'Key').text = 'synthetic.bin'
        with self.assertRaises(SystemExit):
            verifier.attachment_owner(model)

    def test_failed_collect_clears_previous_pass(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output = root / 'evidence.json'; output.write_text(json.dumps({'status': 'passed'}))
            with patch.object(verifier, 'WORK', root), patch.object(verifier, 'state', side_effect=RuntimeError):
                with self.assertRaises(RuntimeError):
                    verifier.collect(Path('unused-client'))
            self.assertEqual(json.loads(output.read_text())['status'], 'incomplete')


if __name__ == '__main__':
    unittest.main()
