"""Build provenance and interrupted-cache regression; no real app compilation."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from macos_build_source_guard import MacosBuildSourceGuard, source_snapshot


class BuildGuardTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)
        self.source = self.root / 'apps/desktop/lib/main.dart'
        self.source.parent.mkdir(parents=True)
        self.source.write_text('original code')
        (self.root / '.gitignore').write_text('target/\napps/desktop/.dart_tool/\n')
        self.cache = self.root / 'apps/desktop/.dart_tool/flutter_build'
        self.cache.mkdir(parents=True)
        self.cached = self.cache / 'owned-assembly'
        self.cached.write_text('cached')

    def test_success_keeps_cache_and_records_frozen_inputs(self):
        with MacosBuildSourceGuard(self.root) as guard:
            guard.capture()
            guard.finish()
        self.assertTrue(self.cached.exists())
        state = self.root / 'target/build-state'
        self.assertFalse((state / 'macos-incomplete.json').exists())
        self.assertTrue(json.loads((state / 'macos-release-source.json').read_text())['inputs_unchanged'])

    def test_changed_source_rejects_and_next_attempt_refreshes_only_dart_cache(self):
        rust_cache = self.root / 'target/local-product/keep-rust-cache'
        rust_cache.parent.mkdir(parents=True)
        rust_cache.write_text('retain')
        with self.assertRaisesRegex(RuntimeError, 'Sources changed'):
            with MacosBuildSourceGuard(self.root) as guard:
                guard.capture()
                self.source.write_text('new code during assembly')
                guard.finish()
        self.assertTrue(self.cached.exists())
        self.assertFalse((self.root / 'target/build-state/macos-release-source.json').exists())
        with MacosBuildSourceGuard(self.root) as guard:
            self.assertFalse(self.cache.exists())
            self.assertEqual(rust_cache.read_text(), 'retain')
            guard.capture()
            guard.finish()

    def test_changed_then_restored_bytes_still_reject_mixed_build(self):
        with MacosBuildSourceGuard(self.root) as guard:
            guard.capture()
            self.source.write_text('temporary different code')
            self.source.write_text('original code')
            with self.assertRaisesRegex(RuntimeError, 'Sources changed'):
                guard.verify()

    def test_new_untracked_source_and_deletion_are_detected(self):
        with MacosBuildSourceGuard(self.root) as guard:
            guard.capture()
            added = self.source.with_name('new.dart')
            added.write_text('new code')
            with self.assertRaises(RuntimeError):
                guard.verify()
        before = source_snapshot(self.root)
        added.unlink()
        self.assertNotEqual(before, source_snapshot(self.root))

    def test_generated_ignored_output_does_not_invalidate(self):
        with MacosBuildSourceGuard(self.root) as guard:
            guard.capture()
            self.cached.write_text('new build output')
            guard.finish()

    def test_active_second_builder_cannot_delete_cache(self):
        with MacosBuildSourceGuard(self.root) as guard:
            guard.capture()
            with self.assertRaises(BlockingIOError):
                with MacosBuildSourceGuard(self.root):
                    self.fail('second build acquired active lock')
            self.assertTrue(self.cached.exists())
            guard.finish()

    def test_failed_builder_marks_next_assembly_for_refresh(self):
        with self.assertRaises(ValueError):
            with MacosBuildSourceGuard(self.root):
                raise ValueError('compiler failed')
        with MacosBuildSourceGuard(self.root) as guard:
            self.assertFalse(self.cache.exists())
            guard.capture()
            guard.finish()

    def test_cache_symlink_is_refused_without_touching_external_files(self):
        with MacosBuildSourceGuard(self.root):
            pass  # incomplete prior assembly
        self.cached.unlink()
        self.cache.rmdir()
        outside = self.root / 'outside'
        outside.mkdir()
        retained = outside / 'retained'
        retained.write_text('untouched')
        self.cache.symlink_to(outside, target_is_directory=True)
        with self.assertRaisesRegex(RuntimeError, 'symlinks'):
            with MacosBuildSourceGuard(self.root):
                self.fail('unsafe assembly path accepted')
        self.assertEqual(retained.read_text(), 'untouched')

    def test_stale_proof_temporary_does_not_block_recovery(self):
        state = self.root / 'target/build-state'
        state.mkdir(parents=True)
        (state / 'macos-release-source.tmp').write_text('interrupted proof')
        with MacosBuildSourceGuard(self.root) as guard:
            guard.capture()
            guard.finish()
        self.assertFalse((state / 'macos-release-source.tmp').exists())

    def test_runner_never_seals_or_launches_mixed_source_build(self):
        import run_macos
        def fake_run(command, cwd=None):
            if command[:2] == ['cargo', 'build']:
                self.source.write_text('changed during Rust compilation')
        with patch.object(run_macos, 'ROOT', self.root), patch.object(run_macos, 'APP', self.root / 'apps/desktop'), patch.object(run_macos, 'run', side_effect=fake_run), patch.object(run_macos, 'verify_macos_deployment'), patch.object(run_macos, 'seal') as seal, patch.object(sys, 'argv', ['run_macos.py']):
            with self.assertRaisesRegex(RuntimeError, 'Sources changed'):
                run_macos.main()
            seal.assert_not_called()
        self.assertTrue((self.root / 'target/build-state/macos-incomplete.json').exists())

    def test_runner_captures_generated_registration_after_dependency_resolution(self):
        import run_macos
        def fake_run(command, cwd=None):
            if command[-2:] == ['pub', 'get']:
                generated = self.root / 'apps/desktop/macos/Generated.swift'
                generated.parent.mkdir(parents=True)
                generated.write_text('generated by dependency resolution')
        with patch.object(run_macos, 'ROOT', self.root), patch.object(run_macos, 'APP', self.root / 'apps/desktop'), patch.object(run_macos, 'run', side_effect=fake_run), patch.object(run_macos, 'verify_macos_deployment'), patch.object(run_macos, 'seal') as seal, patch.object(sys, 'argv', ['run_macos.py', '--build-only']):
            run_macos.main()
            seal.assert_called_once()
        self.assertTrue((self.root / 'target/build-state/macos-release-source.json').exists())


if __name__ == '__main__':
    unittest.main()
