"""Exercise real macOS packaging and ownership cleanup with synthetic files."""
from contextlib import chdir
from dataclasses import replace
import json
import os
from pathlib import Path
import plistlib
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
sys.path.insert(0, str(TOOLS / 'macos'))

if sys.platform == 'darwin':
    import pwd
    import chrome_host
    import package
    import test_package
    from installer.checksums import verify_sha256sums
    from installer.spec import load_spec


@unittest.skipUnless(sys.platform == 'darwin', 'macOS installer tests require macOS')
class MacOSInstallerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary_temporary = tempfile.TemporaryDirectory()
        cls.synthetic_binary = Path(cls.binary_temporary.name) / 'Keeva'
        try:
            subprocess.run(['/usr/bin/clang', '-x', 'c', '-', '-o', cls.synthetic_binary],
                           input='#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n',
                           text=True, check=True, capture_output=True)
        except BaseException:
            cls.binary_temporary.cleanup()
            raise

    @classmethod
    def tearDownClass(cls):
        cls.binary_temporary.cleanup()

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name).resolve()
        self.spec = load_spec()
        self.app = self.root / '合成应用' / 'Keeva.app'
        contents = self.app / 'Contents'
        (contents / 'MacOS').mkdir(parents=True)
        (contents / 'Helpers').mkdir()
        (contents / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleIdentifier': self.spec.host_id, 'CFBundleExecutable': 'Keeva',
            'CFBundleShortVersionString': self.spec.version_short,
            'CFBundleVersion': self.spec.build_number, 'CFBundlePackageType': 'APPL',
            'CFBundleIconFile': 'AppIcon',
        }))
        (contents / 'Resources').mkdir()
        (contents / 'Resources/AppIcon.icns').write_bytes(b'icns\x00\x00\x00\x08')
        executable = contents / 'MacOS/Keeva'
        shutil.copy2(self.synthetic_binary, executable)
        shutil.copyfile(executable, self.app / self.spec.macos.helper_rel_path)
        (self.app / self.spec.macos.helper_rel_path).chmod(0o755)
        self.home = self.root / '合成用户'
        self.home.mkdir()
        self.other_home = self.root / '其他用户'
        self.other_home.mkdir()
        self.manifest = self.home / self.spec.macos.user_manifest_rel_path
        self.other_manifest = self.other_home / self.spec.macos.user_manifest_rel_path
        self.environment = dict(os.environ, HOME=str(self.home), USER=pwd.getpwuid(os.getuid()).pw_name)
        self.environment.pop('SUDO_USER', None)
        self.real_run = subprocess.run

    def codesign_only(self, args, **kwargs):
        if str(args[0]) != 'codesign':
            if str(args[0]) in ('pkgbuild', 'productbuild'):
                result = self.real_run(args, **kwargs, capture_output=True)
                self.assertNotIn(b'warning', result.stderr.lower(), result.stderr.decode())
                return result
            return self.real_run(args, **kwargs)
        extraction = next((str(arg) for arg in args if str(arg).startswith('--extract-certificates=')), None)
        if extraction:
            Path(extraction.split('=', 1)[1] + '0').write_bytes(b'synthetic shared leaf certificate')
        if '-dvv' in args:
            return subprocess.CompletedProcess(args, 0, '', 'CodeDirectory v=20500 flags=0x10000(runtime)\n')
        stdout = b''
        if '--entitlements' in args:
            expected = package.RELEASE_APP_ENTITLEMENTS if Path(args[-1]).suffix == '.app' else {}
            stdout = plistlib.dumps(expected)
        return subprocess.CompletedProcess(args, 0, stdout, b'')

    def codesign_and_hdiutil(self, args, **kwargs):
        """Fake disk/icon operations here; test-package-macos exercises the real DMG."""
        tool = str(args[0])
        if tool == '/usr/bin/SetFile':
            self.assertEqual(list(args[1:3]), ['-a', 'C'])
            self.assertTrue(Path(args[-1]).is_dir())
            return subprocess.CompletedProcess(args, 0, b'', b'')
        if tool == '/usr/bin/GetFileInfo':
            self.assertEqual(args[1], '-aC')
            self.assertTrue(Path(args[-1]).exists())
            return subprocess.CompletedProcess(args, 0, '1\n', '')
        if tool == '/usr/bin/osascript' and 'setIconForFileOptions' in kwargs.get('input', ''):
            self.assertEqual(list(args[1:4]), ['-l', 'JavaScript', '-'])
            self.assertTrue(Path(args[-2]).is_file())
            self.assertTrue(Path(args[-1]).is_file())
            return subprocess.CompletedProcess(args, 0, 'ok\n', '')
        if tool != 'hdiutil':
            return self.codesign_only(args, **kwargs)
        action = args[1]
        sidecar = self.root / 'fake-image-contents'
        if action == 'create':
            source = Path(args[args.index('-srcfolder') + 1])
            self.assertEqual(sorted(path.name for path in source.iterdir()), ['.VolumeIcon.icns', 'Keeva.pkg'])
            self.assertEqual(args[args.index('-format') + 1], 'UDRW')
            sidecar.mkdir()
            for name in ('.VolumeIcon.icns', 'Keeva.pkg'):
                shutil.copyfile(source / name, sidecar / name)
            shutil.copyfile(source / 'Keeva.pkg', Path(args[-1]))
        elif action == 'attach':
            self.assertIn('-nobrowse', args)
            if '-readwrite' in args:
                self.assertIn('-noverify', args)
            else:
                self.assertIn('-readonly', args)
                self.assertNotIn('-noverify', args)
            mount = Path(args[args.index('-mountpoint') + 1])
            self.assertEqual(Path(args[-1]).read_bytes(), (sidecar / 'Keeva.pkg').read_bytes())
            for name in ('.VolumeIcon.icns', 'Keeva.pkg'):
                shutil.copyfile(sidecar / name, mount / name)
        elif action == 'detach':
            mount = Path(args[2])
            self.assertIn('-force', args)
            self.assertEqual(sorted(path.name for path in mount.iterdir()), ['.VolumeIcon.icns', 'Keeva.pkg'])
            for name in ('.VolumeIcon.icns', 'Keeva.pkg'):
                (mount / name).unlink()
        elif action == 'convert':
            self.assertEqual(args[args.index('-format') + 1], 'UDZO')
            shutil.copyfile(Path(args[2]), Path(args[args.index('-o') + 1]))
        else:
            raise AssertionError(f'Unexpected disk image action: {action}')
        return subprocess.CompletedProcess(args, 0, b'', b'')

    def scripts(self, spec=None):
        directory = self.root / 'scripts'
        package.generate_scripts(directory, spec or self.spec)
        return directory

    def write_legacy(self, path=None, *, name=None, helper=None):
        path = path or self.manifest
        path.parent.mkdir(parents=True, exist_ok=True)
        data = {'name': name or self.spec.host_id,
                'path': helper or str(self.app / self.spec.macos.helper_rel_path)}
        path.write_text(json.dumps(data), encoding='utf-8')
        return path.read_bytes()

    def execute(self, script, env=None):
        return self.real_run([script], env=env or self.environment, capture_output=True, text=True)

    def test_real_distribution_round_trip_and_checksum_tampering(self):
        output = self.root / '输出' / 'Keeva.dmg'
        expanded = self.root / 'expanded'
        # Both modules use the same subprocess module, so this patches both call paths.
        with patch.object(package.subprocess, 'run', side_effect=self.codesign_and_hdiutil) as calls:
            package.build(self.app, output, None, None)
            test_package.inspect_package(output, expanded_out=expanded)
        commands = [call.args[0] for call in calls.call_args_list]
        self.assertTrue(any(str(command[0]) == 'pkgbuild' for command in commands))
        product = next(command for command in commands if str(command[0]) == 'productbuild')
        self.assertIn('--distribution', product)
        self.assertIn('--resources', product)
        self.assertNotIn('--sign', product)
        image = next(command for command in commands if str(command[0]) == 'hdiutil' and command[1] == 'create')
        self.assertEqual(image[image.index('-format') + 1], 'UDRW')
        self.assertEqual(image[image.index('-fs') + 1], 'HFS+')
        self.assertEqual(image[image.index('-volname') + 1], self.spec.app_name)
        disk_actions = [command[1] for command in commands if str(command[0]) == 'hdiutil']
        self.assertEqual(disk_actions, ['create', 'attach', 'detach', 'convert', 'attach', 'detach'])
        convert = next(command for command in commands if str(command[0]) == 'hdiutil' and command[1] == 'convert')
        self.assertEqual(convert[convert.index('-format') + 1], 'UDZO')
        flags = [command for command in commands if str(command[0]) == '/usr/bin/SetFile']
        self.assertEqual(len(flags), 1)
        self.assertEqual(list(flags[0][1:3]), ['-a', 'C'])
        icon_calls = [call for call in calls.call_args_list
                      if 'setIconForFileOptions' in call.kwargs.get('input', '')]
        self.assertEqual([Path(call.args[0][-1]).name for call in icon_calls], ['Keeva.pkg', 'Keeva.dmg'])
        icon_checks = [command for command in commands if str(command[0]) == '/usr/bin/GetFileInfo']
        self.assertEqual(len(icon_checks), 2)
        self.assertTrue(all(command[1] == '-aC' for command in icon_checks))
        verifications = [command for command in commands if str(command[0]) == 'codesign' and '--verify' in command]
        self.assertEqual(len(verifications), 4)
        for command in verifications:
            for flag in ('--deep', '--strict', '-R'):
                self.assertIn(flag, command)
        self.assertEqual(verify_sha256sums(output.parent / 'SHA256SUMS.txt', output.parent), [output.name])
        component = expanded / 'Keeva-component.pkg'
        info = ET.parse(component / 'PackageInfo').getroot()
        bundle = info.find('bundle')
        self.assertIsNotNone(bundle)
        self.assertEqual(bundle.get('path'), './Applications/Keeva.app')
        self.assertEqual(info.get('relocatable'), 'false')
        self.assertEqual(info.find('./upgrade-bundle/bundle').get('id'), self.spec.host_id)
        self.assertEqual(info.find('./strict-identifier/bundle').get('id'), self.spec.host_id)
        self.assertIsNone(info.find('./relocate/bundle'))
        for name in ('preinstall', 'postinstall'):
            script = component / 'Scripts' / name
            self.assertEqual(script.stat().st_mode & 0o777, 0o755)
            self.real_run(['/bin/sh', '-n', script], check=True)
        postinstall = component / 'Scripts/postinstall'
        self.write_legacy()
        other = self.write_legacy(self.other_manifest)
        result = self.execute(postinstall)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.manifest.exists(), result.stderr)
        self.assertEqual(self.other_manifest.read_bytes(), other)
        xml = expanded / 'Distribution'
        original = xml.read_bytes()
        for tag, attribute, value, message in (
            ('options', 'hostArchitectures', 'x86_64', 'architecture'),
            ('options', 'rootVolumeOnly', 'false', 'root volume'),
            ('background-darkAqua', 'file', 'wrong.png', 'reference'),
        ):
            with self.subTest(tag=tag):
                tree = ET.ElementTree(ET.fromstring(original))
                tree.getroot().find(tag).set(attribute, value)
                tree.write(xml)
                with self.assertRaisesRegex(AssertionError, message):
                    test_package.inspect_expanded(expanded)
        tree = ET.ElementTree(ET.fromstring(original))
        tree.getroot().append(ET.Element('domains', {'enable_localSystem': 'true'}))
        tree.write(xml)
        with self.assertRaisesRegex(AssertionError, 'domains'):
            test_package.inspect_expanded(expanded)
        xml.write_bytes(original)
        welcome = expanded / 'Resources/welcome.html'
        welcome.write_text('<h1>Chrome</h1>')
        with self.assertRaisesRegex(ValueError, 'Forbidden installer UI term'):
            test_package.inspect_expanded(expanded)
        output.write_bytes(output.read_bytes() + b'synthetic tamper')
        with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
            test_package.inspect_package(output)

    def test_preinstall_blocks_running_app_without_killing_it(self):
        spec = replace(self.spec, macos=replace(self.spec.macos, install_app_path=str(self.app)))
        scripts = self.scripts(spec)
        for name in ('preinstall', 'postinstall'):
            self.real_run(['/bin/sh', '-n', scripts / name], check=True)
        script = scripts / 'preinstall'
        environment = dict(self.environment, COMMAND_LINE_INSTALL='1')
        idle = self.execute(script, environment)
        self.assertEqual(idle.returncode, 0, idle.stderr)
        with subprocess.Popen([self.app / 'Contents/MacOS/Keeva', '30']) as process:
            try:
                conflict = self.execute(script, environment)
                self.assertNotEqual(conflict.returncode, 0)
                self.assertIn(self.spec.copy['conflict_message'], conflict.stderr)
                self.assertIsNone(process.poll(), 'preinstall must not kill the running app')
            finally:
                process.terminate()
                process.wait(timeout=5)
        retry = self.execute(script)
        self.assertEqual(retry.returncode, 0, retry.stderr)

    def test_preinstall_confirmation_cancels_or_closes_main_and_helper(self):
        spec = replace(self.spec, macos=replace(self.spec.macos, install_app_path=str(self.app)))
        original = (self.scripts(spec) / 'preinstall').read_text(encoding='utf-8')
        for choice in ('cancel', 'close'):
            with self.subTest(choice=choice):
                prompt = self.root / f'prompt-{choice}'
                arguments = self.root / f'prompt-{choice}-arguments'
                prompt.write_text(
                    '#!/bin/sh\n'
                    f'printf "%s\\n" "$@" > {shlex.quote(str(arguments))}\n'
                    '/bin/cat >/dev/null\n'
                    f'printf "%s\\n" {shlex.quote(choice)}\n',
                    encoding='utf-8',
                )
                prompt.chmod(0o755)
                script = self.root / f'preinstall-{choice}'
                script.write_text(original.replace('/usr/bin/osascript', shlex.quote(str(prompt))),
                                  encoding='utf-8')
                script.chmod(0o755)
                environment = dict(self.environment)
                environment.pop('COMMAND_LINE_INSTALL', None)
                unrelated = self.root / 'other-app' / 'Keeva'
                unrelated.parent.mkdir(exist_ok=True)
                shutil.copyfile(self.app / 'Contents/MacOS/Keeva', unrelated)
                unrelated.chmod(0o755)
                with subprocess.Popen([self.app / 'Contents/MacOS/Keeva']) as main, \
                        subprocess.Popen([self.app / spec.macos.helper_rel_path]) as helper, \
                        subprocess.Popen([unrelated]) as other:
                    try:
                        result = self.execute(script, environment)
                        self.assertEqual(arguments.read_text().splitlines()[-4:], [
                            spec.copy['conflict_title'], spec.copy['macos_conflict_prompt'],
                            spec.copy['macos_conflict_close_button'], spec.copy['macos_conflict_cancel_button'],
                        ])
                        self.assertIsNone(other.poll(), 'Other installation paths must not be terminated')
                        if choice == 'cancel':
                            self.assertNotEqual(result.returncode, 0)
                            self.assertIn(spec.copy['conflict_message'], result.stderr)
                            self.assertIsNone(main.poll())
                            self.assertIsNone(helper.poll())
                        else:
                            self.assertEqual(result.returncode, 0, result.stderr)
                            self.assertIsNotNone(main.wait(timeout=5))
                            self.assertIsNotNone(helper.wait(timeout=5))
                    finally:
                        for process in (main, helper, other):
                            if process.poll() is None:
                                process.terminate()
                            process.wait(timeout=5)

    def test_postinstall_preserves_unrelated_malformed_and_unsafe_manifests(self):
        script = self.scripts() / 'postinstall'
        for name, helper in (
            ('third.party', str(self.app / self.spec.macos.helper_rel_path)),
            (self.spec.host_id, '/Applications/Other.app/Contents/Helpers/KeevaNativeMessagingHost'),
            (self.spec.host_id, '/Applications/Keeva.app/Contents/Helpers/Other'),
            (self.spec.host_id, 'relative/Keeva.app/' + self.spec.macos.helper_rel_path),
            (self.spec.host_id, '/Applications/../Keeva.app/' + self.spec.macos.helper_rel_path),
            (self.spec.host_id, '/bad\n/Keeva.app/' + self.spec.macos.helper_rel_path),
        ):
            with self.subTest(name=name, helper=helper):
                previous = self.write_legacy(name=name, helper=helper)
                result = self.execute(script)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.manifest.read_bytes(), previous)
        for text in ('{invalid', 'null', '[]', '{"name":"tech.taicheng.keeva","path":42}'):
            with self.subTest(text=text):
                self.manifest.write_text(text)
                result = self.execute(script)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.manifest.read_text(), text)
        info = self.app / 'Contents/Info.plist'
        data = plistlib.loads(info.read_bytes())
        data['CFBundleIdentifier'] = 'third.party'
        info.write_bytes(plistlib.dumps(data))
        previous = self.write_legacy()
        result = self.execute(script)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.manifest.read_bytes(), previous)

    def test_postinstall_skips_file_and_directory_symlinks_and_other_user(self):
        script = self.scripts() / 'postinstall'
        other = self.write_legacy(self.other_manifest)
        self.manifest.parent.mkdir(parents=True)
        self.manifest.symlink_to(self.other_manifest)
        result = self.execute(script)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(self.manifest.is_symlink())
        self.assertEqual(self.other_manifest.read_bytes(), other)
        linked_home = self.root / 'linked-home'
        linked_home.symlink_to(self.other_home, target_is_directory=True)
        result = self.execute(script, dict(self.environment, HOME=str(linked_home)))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.other_manifest.read_bytes(), other)
        self.manifest.unlink()
        self.manifest.parent.rmdir()
        self.manifest.parent.symlink_to(self.other_manifest.parent, target_is_directory=True)
        result = self.execute(script)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.other_manifest.read_bytes(), other)
        self.manifest.parent.unlink()
        previous = self.write_legacy()
        result = self.execute(script, dict(self.environment, SUDO_USER='synthetic_other_user'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.manifest.read_bytes(), previous)
        self.assertEqual(self.other_manifest.read_bytes(), other)

    def test_postinstall_removes_owned_stale_manifest_and_is_idempotent(self):
        script = self.scripts() / 'postinstall'
        self.write_legacy(helper='/synthetic/removed/Keeva.app/' + self.spec.macos.helper_rel_path)
        for _ in range(2):
            result = self.execute(script)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(self.manifest.exists())

    def test_development_registration_rejects_traversal_before_resolution(self):
        chrome_host.register(self.home, self.app)
        with self.assertRaises(ValueError):
            chrome_host.register(self.home, self.app / '..' / 'Keeva.app')
        with chdir(self.app.parent):
            chrome_host.register(self.home, Path('Keeva.app'))
        chrome_host.verify_manifest(self.manifest, self.spec, str(self.app / chrome_host.HELPER))
        chrome_host.unregister(self.home)
        self.assertFalse(self.manifest.exists())

    def test_signing_gates_reject_certificate_runtime_and_entitlements_drift(self):
        output = self.root / 'rejected.pkg'
        for failure, message in (
            ('certificate', 'same signing certificate'), ('runtime', 'Missing Hardened Runtime'),
            ('entitlements', 'Unexpected Release entitlements'), ('warning', 'entitlements warning'),
        ):
            def reject(args, **kwargs):
                result = self.codesign_only(args, **kwargs)
                if str(args[0]) != 'codesign':
                    return result
                extraction = next((str(arg) for arg in args if str(arg).startswith('--extract-certificates=')), None)
                if failure == 'certificate' and extraction and Path(args[-1]).suffix != '.app':
                    Path(extraction.split('=', 1)[1] + '0').write_bytes(b'different synthetic leaf')
                elif failure == 'runtime' and '-dvv' in args:
                    return subprocess.CompletedProcess(args, 0, '', 'CodeDirectory flags=0x2(adhoc)\n')
                elif failure == 'entitlements' and '--entitlements' in args:
                    return subprocess.CompletedProcess(args, 0, plistlib.dumps({'synthetic.invalid': True}), b'')
                elif failure == 'warning' and '--entitlements' in args:
                    return subprocess.CompletedProcess(args, 0, result.stdout, b'warning: synthetic warning')
                return result

            with self.subTest(failure=failure), patch.object(package.subprocess, 'run', side_effect=reject):
                with self.assertRaisesRegex(SystemExit, message):
                    package.build(self.app, output, None, None)
                self.assertFalse(output.exists())
        with self.assertRaisesRegex(SystemExit, 'Notarization requires INSTALLER_IDENTITY'):
            package.build(self.app, output, None, 'synthetic-profile')
        with self.assertRaisesRegex(SystemExit, 'Expected a .dmg or .pkg output path'):
            package.build(self.app, self.root / 'rejected.zip', None, None)

    def test_uninstall_script_matches_spec_and_terminates_parent_symlink_loop(self):
        script = (TOOLS / 'macos/uninstall.sh').read_text(encoding='utf-8')
        self.assertIn(f"app='{self.spec.macos.install_app_path}'", script)
        self.assertIn(f"manifest='{self.spec.macos.system_manifest_path}'", script)
        self.assertIn(f"receipt='{self.spec.macos.component_id}'", script)
        self.assertIn(f"if [ \"$identifier\" != '{self.spec.host_id}' ]; then", script)
        self.assertIn('while [ -n "$manifest_parent" ] && [ "$manifest_parent" != / ]; do', script)
        self.real_run(['/bin/sh', '-n', str(TOOLS / 'macos/uninstall.sh')], check=True)
        probe = self.root / 'a' / 'b' / 'manifest.json'
        probe.parent.mkdir(parents=True)
        probe.write_text('{}', encoding='utf-8')
        loop = (
            'set -eu\n'
            f'manifest={probe!s}\n'
            'manifest_parent=${manifest%/*}\n'
            'while [ -n "$manifest_parent" ] && [ "$manifest_parent" != / ]; do\n'
            '  [ ! -L "$manifest_parent" ] || exit 2\n'
            '  manifest_parent=${manifest_parent%/*}\n'
            'done\n'
        )
        completed = self.real_run(['/bin/sh', '-c', loop], timeout=5, capture_output=True, text=True)
        self.assertEqual(completed.returncode, 0, completed.stderr)
        linked = self.root / 'linked-dir'
        linked.symlink_to(probe.parent, target_is_directory=True)
        symlink_check = loop.replace(str(probe), str(linked / 'manifest.json'))
        rejected = self.real_run(['/bin/sh', '-c', symlink_check], timeout=5, capture_output=True, text=True)
        self.assertEqual(rejected.returncode, 2)


if __name__ == '__main__':
    unittest.main()
