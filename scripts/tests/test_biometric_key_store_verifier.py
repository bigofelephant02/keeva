import importlib.util
import json
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))
spec = importlib.util.spec_from_file_location('biometric_verifier', SCRIPTS / 'verify_biometric_key_store.py')
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


class SyntheticBiometricVerifierTest(unittest.TestCase):
    def workspace(self, temporary):
        root = Path(temporary).resolve()
        for name in verifier.SOURCES:
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('// synthetic source\n')
        work = root / 'target/native-biometric-key-store'
        work.mkdir(parents=True)
        (work / 'evidence.json').write_text('{"status":"passed"}')
        return root, work

    def test_failed_compile_invalidates_old_receipt_and_never_runs_binary(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, work = self.workspace(temporary)
            with patch.object(verifier, 'ROOT', root), patch.object(verifier, 'WORK', work), patch.object(verifier.platform, 'system', return_value='Darwin'), patch.object(verifier.platform, 'machine', return_value='arm64'), patch.object(verifier.subprocess, 'run', return_value=SimpleNamespace(returncode=1, stdout=b'', stderr=b'synthetic compile failure')) as running:
                with self.assertRaisesRegex(RuntimeError, 'compilation failed'):
                    verifier.verify()
                self.assertEqual(running.call_count, 1)
            self.assertEqual(json.loads((work / 'evidence.json').read_text())['status'], 'incomplete')

    def test_nonmatching_harness_output_cannot_issue_acceptance(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, work = self.workspace(temporary)
            replies = [SimpleNamespace(returncode=0, stdout=b'', stderr=b''), SimpleNamespace(returncode=0, stdout=b'PASS: wrong suite\n', stderr=b'')]
            with patch.object(verifier, 'ROOT', root), patch.object(verifier, 'WORK', work), patch.object(verifier.platform, 'system', return_value='Darwin'), patch.object(verifier.platform, 'machine', return_value='arm64'), patch.object(verifier.subprocess, 'run', side_effect=replies):
                with self.assertRaisesRegex(RuntimeError, 'harness failed'):
                    verifier.verify()
            self.assertEqual(json.loads((work / 'evidence.json').read_text())['status'], 'incomplete')

    def test_exact_mock_suite_records_only_limited_synthetic_acceptance(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, work = self.workspace(temporary)
            replies = [SimpleNamespace(returncode=0, stdout=b'', stderr=b''), SimpleNamespace(returncode=0, stdout=verifier.EXPECTED, stderr=b'')]
            with patch.object(verifier, 'ROOT', root), patch.object(verifier, 'WORK', work), patch.object(verifier.platform, 'system', return_value='Darwin'), patch.object(verifier.platform, 'machine', return_value='arm64'), patch.object(verifier.subprocess, 'run', side_effect=replies) as running:
                result = verifier.verify()
                self.assertIn('-warnings-as-errors', running.call_args_list[0].args[0])
                self.assertIn('arm64-apple-macos12.0', running.call_args_list[0].args[0])
            self.assertEqual(result['status'], 'passed')
            self.assertFalse(result['real_keychain_item_reads_writes_deletes'])
            self.assertFalse(result['biometric_prompts'])
            self.assertFalse(result['product_ui_channel_abi_wired'])
            self.assertFalse(result['store_success_is_enrollment_success'])
            self.assertEqual(result['ownership_tag_attribute_and_conditional_delete'], 'injected matching only')
            self.assertFalse(result['ownership_delete_reads_material'])
            self.assertFalse(result['real_keychain_ownership_matching_verified'])
            self.assertTrue(result['noninteractive_read_context'])


if __name__ == '__main__':
    unittest.main()
