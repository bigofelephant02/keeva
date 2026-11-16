"""Run without Cargo: python3 -m unittest discover -s scripts -p test_verification_timing.py."""
import contextlib
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

from verification_timing import VerificationTimeline, command_identity
import verify_foundation
import run_macos


class TimingTests(unittest.TestCase):
    def test_live_and_terminal_report_do_not_retain_exception_data(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.redirect_stdout(io.StringIO()):
            timeline = VerificationTimeline(directory)
            with timeline.stage('synthetic probe', 'native_probe'):
                live = json.loads(timeline.path.read_text())
                self.assertEqual(live['status'], 'running')
                self.assertEqual(live['stages'][0]['status'], 'running')
            with self.assertRaises(subprocess.CalledProcessError):
                with timeline.stage('failure probe', 'native_probe'):
                    raise subprocess.CalledProcessError(7, ['not-recorded-credential'], output=b'not-recorded-output')
            timeline.finish('failed')
            raw = timeline.path.read_text()
            report = json.loads(raw)
            self.assertNotIn('not-recorded', raw)
            self.assertEqual(report['status'], 'failed')
            self.assertEqual(report['stages'][0]['status'], 'passed')
            self.assertEqual(report['stages'][1]['exit_code'], 7)
            self.assertEqual(report['stages'][1]['error_type'], 'CalledProcessError')
            self.assertGreaterEqual(report['stages'][0]['elapsed_seconds'], 0)

    def test_timeout_and_interrupt_are_distinct_from_pass(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.redirect_stdout(io.StringIO()):
            for error, expected in [(subprocess.TimeoutExpired('probe', 1), 'timed_out'), (KeyboardInterrupt(), 'interrupted')]:
                timeline = VerificationTimeline(directory)
                with self.assertRaises(type(error)):
                    with timeline.stage('probe', 'native_probe'):
                        raise error
                self.assertEqual(json.loads(timeline.path.read_text())['stages'][0]['status'], expected)

    def test_reports_never_overwrite_previous_run(self):
        with tempfile.TemporaryDirectory() as directory:
            first, second = VerificationTimeline(directory), VerificationTimeline(directory)
            self.assertNotEqual(first.path, second.path)
            self.assertTrue(first.path.exists() and second.path.exists())

    def test_command_labels_exclude_temporary_and_injected_values(self):
        label, category = command_identity(('cargo', 'test', '-p', 'vault_kdbx', '--features', 'local-write', '--target-dir', '/private/fixture-sensitive'))
        self.assertEqual(category, 'rust')
        self.assertEqual(label, 'cargo test -p vault_kdbx --features local-write')
        label, _ = command_identity(('/private/fixture-sensitive/native-static', '/private/fixture-sensitive/credentials'))
        self.assertEqual(label, 'native-static')

    def test_cargo_environment_and_exact_arguments_survive_instrumentation(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.redirect_stdout(io.StringIO()), mock.patch.dict('os.environ', {'KEEPLUNE_CARGO_ARGS': '--config private-value=example'}, clear=True):
            timeline = VerificationTimeline(directory)
            with mock.patch.object(verify_foundation, 'TIMELINE', timeline), mock.patch.object(verify_foundation.subprocess, 'run') as run:
                verify_foundation.run('cargo', 'test', '-p', 'vault_kdbx', '--locked', timeout=17)
            args, kwargs = run.call_args
            self.assertEqual(args[0], ('cargo', 'test', '--config', 'private-value=example', '-p', 'vault_kdbx', '--locked'))
            self.assertEqual(kwargs['env']['RUST_TEST_THREADS'], '1')
            self.assertEqual(kwargs['timeout'], 17)
            self.assertTrue(kwargs['check'])
            self.assertNotIn('private-value', timeline.path.read_text())

    def test_one_fixture_build_still_executes_all_five_original_inputs(self):
        commands = []
        with mock.patch.object(verify_foundation, 'run', side_effect=lambda *args, **kwargs: commands.append(args)), mock.patch.object(verify_foundation.platform, 'system', return_value='Darwin'), mock.patch.object(verify_foundation.subprocess, 'check_output', side_effect=['vault_native', 'allowed-symbols']), mock.patch.dict('os.environ', {}, clear=True), contextlib.redirect_stdout(io.StringIO()):
            verify_foundation.main()
        fixture_builds = [args for args in commands if args[:2] == ('cargo', 'build') and 'make_fixture' in args]
        fixture_runs = [args for args in commands if Path(args[0]).name == 'make_fixture']
        self.assertEqual(len(fixture_builds), 1)
        self.assertEqual(len(fixture_runs), 5)
        self.assertEqual([args[-1] for args in fixture_runs[2:]], ['combo', 'keyfile-only', 'empty-combo'])
        self.assertFalse(any(args[:2] == ('cargo', 'run') and 'make_fixture' in args for args in commands))
        # Independent feature and production graph/symbol gates are still present.
        self.assertIn(('cargo', 'test', '-p', 'vault_storage', '--features', 'authorized-storage', '--locked'), commands)
        self.assertIn(('cargo', 'build', '-p', 'vault_native', '--release', '--locked'), commands)
        self.assertIn(('python3', 'scripts/verify_local_product.py'), commands)


class ReleaseBuildTests(unittest.TestCase):
    def test_release_build_resolves_dependencies_once_before_no_pub_build(self):
        commands = []
        with mock.patch.object(run_macos, 'run', side_effect=lambda args, *rest: commands.append(args)), mock.patch.object(run_macos, 'verify_macos_deployment'), mock.patch('sys.argv', ['run_macos.py', '--build-only']), contextlib.redirect_stdout(io.StringIO()):
            run_macos.main()
        pub = ['fvm', 'flutter', '--no-version-check', 'pub', 'get']
        build = ['fvm', 'flutter', '--no-version-check', 'build', 'macos', '--release', '--no-pub']
        source_guard = ['python3', 'scripts/check_first_principle.py']
        self.assertLess(commands.index(source_guard), commands.index(pub))
        self.assertEqual(commands.count(pub), 1)
        self.assertEqual(commands.count(build), 1)
        self.assertLess(commands.index(pub), commands.index(build))
        self.assertTrue(any(args[:2] == ['codesign', '--verify'] for args in commands))

    def test_dependency_failure_prevents_build_instead_of_reusing_stale_packages(self):
        commands = []
        def execute(args, *rest):
            commands.append(args)
            if 'pub' in args and 'get' in args:
                raise subprocess.CalledProcessError(1, args)
        with mock.patch.object(run_macos, 'run', side_effect=execute), mock.patch.object(run_macos, 'verify_macos_deployment'), mock.patch('sys.argv', ['run_macos.py', '--build-only']), self.assertRaises(subprocess.CalledProcessError):
            run_macos.main()
        self.assertFalse(any(args[:5] == ['fvm', 'flutter', '--no-version-check', 'build', 'macos'] for args in commands))


if __name__ == '__main__':
    unittest.main()
