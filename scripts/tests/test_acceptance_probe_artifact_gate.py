import importlib.util
import json
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('probe_artifacts', Path(__file__).resolve().parents[1] / 'macos_system' / 'verify_acceptance_probe.py')
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


class ProbeArtifactGateTest(unittest.TestCase):
    def test_failure_clears_old_pass_before_build(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output = root / 'target/acceptance-stage-probe/evidence.json'
            output.parent.mkdir(parents=True); output.write_text(json.dumps({'status': 'passed'}))
            with patch.object(verifier, 'ROOT', root), patch.object(sys, 'argv', ['verify']), patch.object(verifier, 'run', side_effect=RuntimeError):
                with self.assertRaises(RuntimeError): verifier.main()
            self.assertEqual(json.loads(output.read_text())['status'], 'incomplete')

    def test_product_feature_leak_stops_before_artifact_build(self):
        for feature in ('acceptance-probe', 'legacy-write-harness'):
            with self.subTest(feature=feature), tempfile.TemporaryDirectory() as temporary:
                graph = SimpleNamespace(stdout=f'feature "{feature}"')
                with patch.object(verifier, 'ROOT', Path(temporary)), \
                     patch.object(sys, 'argv', ['verify', '--skip-tests']), \
                     patch.object(verifier, 'run', return_value=graph) as running:
                    with self.assertRaises(SystemExit):
                        verifier.main()
                    self.assertEqual(running.call_count, 1)


if __name__ == '__main__': unittest.main()
