"""Contract tests for Chrome extension packaging and the release workflow."""
import json
from pathlib import Path
import re
import shutil
import sys
import tempfile
import tomllib
import unittest
import zipfile

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS = REPO_ROOT / 'tools'
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from chrome.package import package
from installer.checksums import verify_sha256sums
from installer.spec import load_spec


class ChromePackageTests(unittest.TestCase):
    def _copy_extension(self, root: Path, *, wasm_bytes: bytes = b'\x00asm\x01\x00\x00\x00') -> Path:
        dst = root / 'extensions' / 'chrome'
        shutil.copytree(REPO_ROOT / 'extensions' / 'chrome', dst, ignore=shutil.ignore_patterns('target'))
        wasm = dst / 'crypto' / 'noise.wasm'
        wasm.parent.mkdir(parents=True, exist_ok=True)
        wasm.write_bytes(wasm_bytes)
        (dst / 'crypto' / 'wasm' / 'Cargo.toml').parent.mkdir(parents=True, exist_ok=True)
        (dst / 'README.md').write_text('temp doc\n', encoding='utf-8')
        return dst

    def test_packages_runtime_files_only_and_writes_checksums(self):
        spec = load_spec(REPO_ROOT)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            ext_dir = self._copy_extension(tmp_path)
            out_dir = tmp_path / 'out'
            artifact = package(ext_dir, out_dir, skip_build=True, repo_root=REPO_ROOT)
            expected_name = f'{spec.app_name}-{spec.release_version}-chrome-extension.zip'
            self.assertEqual(artifact.name, expected_name)
            self.assertEqual(verify_sha256sums(out_dir / 'SHA256SUMS.txt', out_dir), [expected_name])
            with zipfile.ZipFile(artifact) as archive:
                names = set(archive.namelist())
                self.assertEqual(json.loads(archive.read('manifest.json'))['version'], spec.chrome_version)
                for required in (
                    'manifest.json',
                    'worker.mjs',
                    'crypto/noise.wasm',
                    'crypto/noise.mjs',
                    'passkey_page.js',
                    'passkey_bridge.js',
                ):
                    self.assertIn(required, names)
                for name in names:
                    self.assertFalse(name.startswith('test/'), f'Unexpected test file: {name}')
                    self.assertFalse(name.startswith('crypto/wasm/'), f'Unexpected wasm source: {name}')
                    self.assertNotEqual(name, 'crypto/build.py')
                    self.assertNotEqual(Path(name).name, '.gitignore')
                    self.assertFalse(name.endswith('.test.mjs'), f'Unexpected test file: {name}')
                    self.assertNotIn(Path(name).suffix, {'.py', '.rs', '.toml', '.lock', '.md'})

    def test_rejects_missing_or_invalid_wasm(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            ext_dir = self._copy_extension(tmp_path)
            (ext_dir / 'crypto' / 'noise.wasm').unlink()
            with self.assertRaisesRegex(ValueError, 'Missing compiled crypto/noise.wasm'):
                package(ext_dir, tmp_path / 'out-missing', skip_build=True, repo_root=REPO_ROOT)

            (ext_dir / 'crypto' / 'noise.wasm').write_bytes(b'not-wasm')
            with self.assertRaisesRegex(ValueError, 'Invalid crypto/noise.wasm'):
                package(ext_dir, tmp_path / 'out-invalid', skip_build=True, repo_root=REPO_ROOT)

    def test_rejects_manifest_version_mismatch(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            ext_dir = self._copy_extension(tmp_path)
            manifest_path = ext_dir / 'manifest.json'
            manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
            manifest['version'] = '9.9.9'
            manifest_path.write_text(json.dumps(manifest), encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'manifest.json version'):
                package(ext_dir, tmp_path / 'out', skip_build=True, repo_root=REPO_ROOT)

    def test_release_workflow_contract(self):
        workflow = REPO_ROOT / '.github' / 'workflows' / 'release.yml'
        self.assertTrue(workflow.is_file(), 'Missing .github/workflows/release.yml')
        text = workflow.read_text(encoding='utf-8')
        for snippet in (
            "tags: ['v*']",
            'workflow_dispatch:',
            'contents: write',
            'prepare:',
            'package-macos:',
            '[self-hosted, macOS, ARM64, keeva-apple]',
            'ORIG_DEFAULT_FILE',
            'package-windows:',
            'package-android:',
            'package-chrome:',
            'release:',
            'tools/macos/package.py',
            'tools/macos/test_package.py',
            'tools/windows/package.py',
            'tools/windows/test_package.py',
            'tools/chrome/package.py',
            'spec.release_version',
            'spec.chrome_version',
        ):
            self.assertIn(snippet, text, f'Release workflow missing contract: {snippet}')

    def test_workflows_pin_rust_toolchain_matching_toml(self):
        toolchain_toml = tomllib.loads(
            (REPO_ROOT / 'rust-toolchain.toml').read_text(encoding='utf-8')
        )
        expected_channel = toolchain_toml['toolchain']['channel']
        workflows = sorted((REPO_ROOT / '.github' / 'workflows').glob('*.yml'))
        self.assertTrue(workflows, 'Expected workflow YAML files')
        found_total = 0
        for workflow in workflows:
            lines = workflow.read_text(encoding='utf-8').splitlines()
            for idx, line in enumerate(lines):
                if 'uses: dtolnay/rust-toolchain@master' not in line:
                    continue
                found_total += 1
                indent = len(line) - len(line.lstrip())
                block = []
                for follow in lines[idx + 1 :]:
                    stripped = follow.lstrip()
                    if stripped and (
                        len(follow) - len(stripped) < indent or stripped.startswith('- ')
                    ):
                        break
                    block.append(follow)
                block_text = '\n'.join(block)
                match = re.search(r'^\s*toolchain:\s*["\']?([^"\'\s#]+)["\']?\s*$', block_text, re.MULTILINE)
                self.assertIsNotNone(
                    match,
                    f'{workflow.name}:{idx + 1} missing required toolchain input for dtolnay/rust-toolchain',
                )
                self.assertEqual(
                    match.group(1),
                    expected_channel,
                    f'{workflow.name}:{idx + 1} toolchain {match.group(1)} differs from rust-toolchain.toml ({expected_channel})',
                )
        self.assertEqual(found_total, 9, f'Expected 9 rust-toolchain steps across CI/Release, found {found_total}')

    def test_ci_workflow_covers_all_four_platforms(self):
        ci_text = (REPO_ROOT / '.github' / 'workflows' / 'ci.yml').read_text(encoding='utf-8')
        for job in ('checks:', 'windows:', 'macos:', 'linux:', 'android:', 'chrome:'):
            self.assertIn(f'\n  {job}\n', ci_text, f'ci.yml missing platform job: {job}')
        self.assertIn('[self-hosted, macOS, ARM64, keeva-apple]', ci_text)
        self.assertIn("if: github.event_name != 'pull_request'", ci_text)


if __name__ == '__main__':
    unittest.main()
