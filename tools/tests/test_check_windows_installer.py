"""Isolated CLI tests for the native Windows installer build contract."""
import os
from dataclasses import replace
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.spec import load_spec
from windows.package import PE_MACHINES, render, verify_matching_signatures
from windows.test_package import check_package

PACKAGE = TOOLS / 'windows/package.py'
CHECKER = TOOLS / 'windows/test_package.py'


def synthetic_pe(arch: str = 'x64') -> bytes:
    pe_offset = 0x40
    dos = bytearray(pe_offset)
    dos[0:2] = b'MZ'
    dos[0x3C:0x40] = pe_offset.to_bytes(4, 'little')
    return bytes(dos) + b'PE\x00\x00' + PE_MACHINES[arch].to_bytes(2, 'little') + b'\x00' * 16


class WindowsInstallerTest(unittest.TestCase):
    def bundle(self, root, missing=None, arch='x64'):
        bundle = root / '合成 bundle'
        bundle.mkdir()
        spec = load_spec()
        pe_bytes = synthetic_pe(arch)
        for name in (spec.windows.app_exe, spec.windows.helper_exe, spec.windows.facade_dll, 'flutter_windows.dll'):
            if name != missing:
                (bundle / name).write_bytes(pe_bytes)
        if missing != 'data/':
            (bundle / 'data').mkdir()
            if missing != 'data/icudtl.dat':
                (bundle / 'data/icudtl.dat').write_bytes(b'synthetic icu')
            if missing != 'data/app.so':
                (bundle / 'data/app.so').write_bytes(b'synthetic aot')
            if missing != 'data/flutter_assets/':
                (bundle / 'data/flutter_assets').mkdir()
                (bundle / 'data/flutter_assets/synthetic.txt').write_text('synthetic asset')
        return bundle

    def run_package(self, bundle, output, arch='x64', *options, env=None):
        return subprocess.run([
            sys.executable, '-B', str(PACKAGE), '--arch', arch,
            '--bundle-dir', str(bundle), '--output-dir', str(output), *options,
        ], capture_output=True, text=True, env=env)

    def fake_iscc(self, root, fail=False, no_output=False):
        script = root / 'fake iscc.py'
        script.write_text(
            'import pathlib, sys\n'
            'text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8-sig")\n'
            'values = dict(line.split("=", 1) for line in text.split("[Setup]\\n")[1].split("[Messages]")[0].splitlines() if "=" in line)\n'
            + ('sys.exit(7)\n' if fail else '' if no_output else
               'out = pathlib.Path(values["OutputDir"]) / (values["OutputBaseFilename"] + ".exe")\n'
               'out.write_bytes(b"synthetic compiled installer")\n'), encoding='utf-8',
        )
        if os.name == 'nt':
            wrapper = root / 'fake iscc.cmd'
            wrapper.write_text(f'@"{sys.executable}" "{script}" %*\r\n', encoding='utf-8', newline='')
        else:
            wrapper = root / 'fake iscc'
            wrapper.write_text(f'#!{sys.executable}\n' + script.read_text(encoding='utf-8'), encoding='utf-8', newline='\n')
            wrapper.chmod(0o755)
        return wrapper

    def test_each_missing_core_payload_is_rejected_for_both_arches(self):
        for arch in load_spec().windows.arches:
            for missing in (
                'Keeva.exe', 'KeevaNativeMessagingHost.exe', 'keeva_facade.dll',
                'flutter_windows.dll', 'data/', 'data/icudtl.dat', 'data/app.so', 'data/flutter_assets/',
            ):
                with self.subTest(arch=arch, missing=missing), tempfile.TemporaryDirectory() as temp:
                    root = Path(temp)
                    bundle, output = self.bundle(root, missing, arch=arch), root / 'output'
                    result = self.run_package(bundle, output, arch, '--render-only')
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(missing, result.stderr)
                    self.assertFalse(output.exists())

    def test_render_only_validates_both_arches_without_a_compiler(self):
        for arch in load_spec().windows.arches:
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                bundle, output = self.bundle(root, arch=arch), root / '合成 {output}'
                result = self.run_package(bundle, output, arch, '--render-only', '--iscc', str(root / 'absent'))
                self.assertEqual(result.returncode, 0, result.stderr)
                iss = (output / 'staging' / 'keeva.iss').read_text(encoding='utf-8-sig')
                self.assertIn(f'OutputDir={output.resolve()}\n', iss)
                self.assertEqual(len(list((output / 'staging').iterdir())), 10)
                self.assertFalse(list(output.glob('*.exe')))
                self.assertFalse((output / 'SHA256SUMS.txt').exists())
                check_package(output / 'staging', arch)
                checked = subprocess.run([
                    sys.executable, '-B', str(CHECKER), '--staging-dir', str(output / 'staging'), '--arch', arch,
                ], capture_output=True, text=True)
                self.assertEqual(checked.returncode, 0, checked.stderr)

    def test_fake_compiler_produces_verified_release_checksums_for_both_arches(self):
        for arch in load_spec().windows.arches:
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                bundle, output = self.bundle(root, arch=arch), root / 'output'
                result = self.run_package(bundle, output, arch, '--iscc', str(self.fake_iscc(root)))
                self.assertEqual(result.returncode, 0, result.stderr)
                check_package(output / 'staging', arch)
                artifact = next(output.glob('*.exe'))
                sums = output / 'SHA256SUMS.txt'
                raw = sums.read_bytes()
                self.assertNotIn(b'\r\n', raw)
                self.assertIn(artifact.name.encode('utf-8'), raw)
                sums.unlink()
                with self.assertRaises(OSError):
                    check_package(output / 'staging', arch)
                sums.write_bytes(raw)
                artifact.write_bytes(b'tampered synthetic installer')
                with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
                    check_package(output / 'staging', arch)

    def test_missing_nonexecutable_and_failing_compilers_fail_without_checksums(self):
        for mode in ('missing', 'not_executable', 'nonzero', 'no_output', 'default_missing'):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                bundle, output = self.bundle(root), root / 'output'
                env = None
                if mode == 'default_missing':
                    env = dict(os.environ, PATH=str(root))
                    options = []
                else:
                    compiler = self.fake_iscc(root, fail=mode == 'nonzero', no_output=mode == 'no_output')
                    if mode == 'missing':
                        compiler = root / 'absent iscc'
                    elif mode == 'not_executable':
                        compiler = root / 'iscc directory'
                        compiler.mkdir()
                    options = ['--iscc', str(compiler)]
                result = self.run_package(bundle, output, 'x64', *options, env=env)
                self.assertNotEqual(result.returncode, 0)
                expected = 'exit status 7' if mode == 'nonzero' else 'expected installer' if mode == 'no_output' else 'compiler not found'
                self.assertIn(expected, result.stderr)
                self.assertFalse((output / 'SHA256SUMS.txt').exists())

    def test_invalid_architecture_and_bundle_output_overlap_are_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = self.bundle(root)
            invalid = self.run_package(bundle, root / 'output', 'x86', '--render-only')
            self.assertNotEqual(invalid.returncode, 0)
            for output in (bundle, bundle / 'output'):
                result = self.run_package(bundle, output, 'x64', '--render-only')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('outside the bundle', result.stderr)

    def test_renderer_rejects_forbidden_custom_copy_before_creating_output(self):
        spec = load_spec()
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = self.bundle(root)
            for term in spec.forbidden_ui_terms:
                with self.subTest(term=term):
                    copy = dict(spec.copy, install_title=spec.copy['install_title'] + term.upper())
                    with self.assertRaisesRegex(ValueError, 'Forbidden installer UI term'):
                        render(bundle, root / 'output', 'x64', replace(spec, copy=copy))
                    self.assertFalse((root / 'output').exists())

    def test_validator_rejects_guard_copy_manifest_and_bitmap_drift(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle, output = self.bundle(root), root / 'output'
            result = self.run_package(bundle, output, 'x64', '--render-only')
            self.assertEqual(result.returncode, 0, result.stderr)
            staging = output / 'staging'
            script = staging / 'keeva.iss'
            original = script.read_text(encoding='utf-8-sig')
            for before, after in (
                ('CloseApplications=no', 'CloseApplications=yes'),
                ('Root: HKA;', 'Root: HKCU32;'),
                ('OppositeRoot := HKLM64;', 'OppositeRoot := HKCU64;'),
                ('Flags: unchecked', 'Flags: checkedonce'),
                ('install_title=安装 Keeva', 'install_title=Chrome'),
                ('Installed = 1', 'Installed = 0'),
                ('MoveFileEx(Temporary, Destination, 9)', 'RenameFile(Temporary, Destination)'),
                ('): LongBool;', '): Boolean;'),
                ('if not WaitForKeevaExit then\n      Abort;', 'if not WaitForKeevaExit then\n      RaiseException(\'x\');'),
                ('Type: files; Name: "{app}\\tech.taicheng.keeva.json"', 'Type: filesandordirs; Name: "{userappdata}\\Keeva"'),
            ):
                with self.subTest(after=after):
                    self.assertIn(before, original)
                    script.write_text(original.replace(before, after), encoding='utf-8-sig', newline='\n')
                    with self.assertRaises(ValueError):
                        check_package(staging, 'x64')
            script.write_text(original, encoding='utf-8-sig', newline='\n')
            manifest = staging / 'tech.taicheng.keeva.json'
            content = manifest.read_text(encoding='utf-8')
            manifest.write_text(content.replace('KeevaNativeMessagingHost.exe', 'wrong.exe'), encoding='utf-8', newline='\n')
            with self.assertRaisesRegex(ValueError, 'manifest differs'):
                check_package(staging, 'x64')
            manifest.write_text(content, encoding='utf-8', newline='\n')
            bitmap = staging / 'wizard-light-100.bmp'
            content = bitmap.read_bytes()
            bitmap.write_bytes(content[:28] + b'\x20\x00' + content[30:])
            with self.assertRaises(ValueError):
                check_package(staging, 'x64')

    def test_windows_dev_chrome_host_register_and_unregister(self):
        from windows import chrome_host

        with tempfile.TemporaryDirectory() as temp:
            bundle = self.bundle(Path(temp))
            written = []
            deleted = []
            manifest = chrome_host.register(
                bundle,
                reg_writer=lambda subkey, value: written.append((subkey, value)),
            )
            self.assertTrue(manifest.is_file())
            self.assertEqual(
                written,
                [(chrome_host.CHROME_REGISTRY_SUBKEY, str(manifest))],
            )
            chrome_host.unregister(
                bundle_dir=bundle,
                reg_deleter=lambda subkey: deleted.append(subkey),
            )
            self.assertFalse(manifest.exists())
            self.assertEqual(deleted, [chrome_host.CHROME_REGISTRY_SUBKEY])

    def test_rejects_wrong_pe_arch_and_pdb_symbols(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle, output = self.bundle(root, arch='x64'), root / 'output'
            (bundle / 'KeevaNativeMessagingHost.exe').write_bytes(synthetic_pe('arm64'))
            result = self.run_package(bundle, output, 'x64', '--render-only')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('PE architecture mismatch', result.stderr)

            (bundle / 'KeevaNativeMessagingHost.exe').write_bytes(synthetic_pe('x64'))
            (bundle / 'Keeva.pdb').write_bytes(b'debug symbols')
            result = self.run_package(bundle, output, 'x64', '--render-only')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Keeva.pdb', result.stderr)

    def test_sign_command_signs_payload_and_installer_and_verifies_thumbprint_match(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle, output = self.bundle(root, arch='x64'), root / 'output'
            log = root / 'signed.log'
            signer = root / 'fake_sign.py'
            signer.write_text(
                f'import pathlib, sys\n'
                f'target = pathlib.Path(sys.argv[1])\n'
                f'with open({str(log)!r}, "a", encoding="utf-8") as f:\n'
                f'    f.write(target.name + "\\n")\n'
                f'with open(target, "ab") as f:\n'
                f'    f.write(b"SIGNED")\n',
                encoding='utf-8',
            )
            sign_cmd = f'"{sys.executable}" "{signer}" "{{file}}"'
            result = self.run_package(
                bundle, output, 'x64',
                '--iscc', str(self.fake_iscc(root)),
                '--sign-command', sign_cmd,
                '--skip-signature-verify',
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            signed_names = log.read_text(encoding='utf-8').splitlines()
            spec = load_spec()
            installer_name = f'{spec.app_name}-{spec.release_version}-x64-setup.exe'
            self.assertEqual(
                signed_names,
                [spec.windows.app_exe, spec.windows.helper_exe, spec.windows.facade_dll, installer_name],
            )
            check_package(output / 'staging', 'x64', output)
            self.assertEqual(
                verify_matching_signatures(
                    [bundle / spec.windows.app_exe, bundle / spec.windows.helper_exe],
                    query_fn=lambda _: 'ABCDEF0123456789',
                ),
                'ABCDEF0123456789',
            )
            with self.assertRaisesRegex(ValueError, 'Mismatched Authenticode'):
                verify_matching_signatures(
                    [bundle / spec.windows.app_exe, bundle / spec.windows.helper_exe],
                    query_fn=lambda p: 'AAA' if p.name == spec.windows.app_exe else 'BBB',
                )


if __name__ == '__main__':
    unittest.main()
