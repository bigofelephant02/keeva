"""Isolated tests for Linux packaging and Chrome/Chromium dev host registration."""
import os
from pathlib import Path
import sys
import tempfile
import unittest

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from installer.spec import load_spec
from linux.chrome_host import register, unregister
from linux.package import ELF_MACHINES, package
from linux.test_package import check_packages


def synthetic_elf(arch: str = 'x64') -> bytes:
    header = bytearray(64)
    header[0:4] = b'\x7fELF'
    header[4] = 2  # ELFCLASS64
    header[5] = 1  # ELFDATA2LSB
    header[18:20] = ELF_MACHINES[arch].to_bytes(2, 'little')
    return bytes(header)


class LinuxInstallerTest(unittest.TestCase):
    def make_bundle(self, root: Path, arch: str = 'x64', missing: str | None = None) -> Path:
        spec = load_spec()
        bundle = root / 'bundle'
        bundle.mkdir(parents=True)
        elf = synthetic_elf(arch)
        for rel in (
            spec.linux.app_bin,
            spec.linux.helper_bin,
            spec.linux.facade_so,
            'lib/libflutter_linux_gtk.so',
            'lib/libapp.so',
        ):
            if rel == missing:
                continue
            target = bundle / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(elf)
            if rel in (spec.linux.app_bin, spec.linux.helper_bin):
                target.chmod(0o755)
        if missing != 'data/icudtl.dat':
            (bundle / 'data').mkdir(exist_ok=True)
            (bundle / 'data/icudtl.dat').write_bytes(b'synthetic icu')
        if missing != 'data/flutter_assets/':
            assets = bundle / 'data/flutter_assets'
            assets.mkdir(parents=True, exist_ok=True)
            (assets / 'synthetic.txt').write_text('asset', encoding='utf-8')
        return bundle

    def test_packages_and_verifies_deb_and_targz_for_both_arches(self):
        spec = load_spec()
        for arch in spec.linux.arches:
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                bundle = self.make_bundle(root, arch=arch)
                output = root / 'out'
                deb_path, tar_path = package(bundle, output, arch, spec)
                self.assertTrue(deb_path.is_file())
                self.assertTrue(tar_path.is_file())
                check_packages(output, arch, spec)

    def test_missing_payload_and_elf_mismatch_are_rejected(self):
        spec = load_spec()
        for missing in (
            spec.linux.app_bin,
            spec.linux.helper_bin,
            spec.linux.facade_so,
            'lib/libflutter_linux_gtk.so',
            'lib/libapp.so',
            'data/icudtl.dat',
            'data/flutter_assets/',
        ):
            with self.subTest(missing=missing), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                bundle = self.make_bundle(root, arch='x64', missing=missing)
                with self.assertRaises(ValueError):
                    package(bundle, root / 'out', 'x64', spec)

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = self.make_bundle(root, arch='arm64')
            with self.assertRaisesRegex(ValueError, 'ELF architecture mismatch'):
                package(bundle, root / 'out', 'x64', spec)

    def test_debug_symbols_are_rejected(self):
        spec = load_spec()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = self.make_bundle(root, arch='x64')
            (bundle / 'lib/libapp.so.debug').write_bytes(b'debug')
            with self.assertRaisesRegex(ValueError, 'debug symbols'):
                package(bundle, root / 'out', 'x64', spec)

    def test_chrome_host_register_and_unregister(self):
        spec = load_spec()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = self.make_bundle(root, arch='x64')
            home = root / 'home'
            chrome_path, chromium_path = register(bundle, home=home)
            self.assertEqual(chrome_path, home / spec.linux.chrome_user_manifest_rel_path)
            self.assertEqual(chromium_path, home / spec.linux.chromium_user_manifest_rel_path)
            self.assertTrue(chrome_path.is_file())
            self.assertTrue(chromium_path.is_file())
            if os.name != 'nt':
                self.assertEqual(chrome_path.stat().st_mode & 0o777, 0o644)
            unregister(home=home)
            self.assertFalse(chrome_path.exists())
            self.assertFalse(chromium_path.exists())


if __name__ == '__main__':
    unittest.main()
