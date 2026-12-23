import contextlib
import io
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import test_interop as gate


PASS = 'test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out'
EMPTY = PASS.replace('1 passed', '0 passed')


class InteropGateTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        exe_ext = '.cmd' if os.name == 'nt' else ''
        self.cli = self.root / f'keepassxc-cli{exe_ext}'
        self.app = self.root / 'app' / f'keepassxc-cli{exe_ext}'
        self.cache = self.root / 'cache' / f'keepassxc-cli{exe_ext}'
        self.explicit = self.root / f'explicit{exe_ext}'
        self.marker = self.root / 'cargo-ran'
        self.env = {'PATH': str(self.root), 'KEEVA_CARGO_ARGS': '--config "dir with spaces/config.toml"'}
        if os.name == 'nt':
            for key in ('SYSTEMROOT', 'COMSPEC', 'PATHEXT', 'WINDIR'):
                if key in os.environ:
                    self.env[key] = os.environ[key]
        self.executable(self.root / f'cargo{exe_ext}', f'''
import os, sys
from pathlib import Path
Path({str(self.marker)!r}).write_text(os.environ['KEEVA_KEEPASSXC_CLI'])
assert sys.argv[1:] == ['test', '--config', 'dir with spaces/config.toml', '--locked',
                        '--manifest-path', 'tests/interop/Cargo.toml', '--target-dir', 'target']
print('private-output', file=sys.stderr)
print('private-output')
print(os.environ['RESULT'])
sys.exit(int(os.environ['STATUS']))
''')

    def executable(self, path, body):
        path.parent.mkdir(parents=True, exist_ok=True)
        if os.name == 'nt':
            script = path.with_suffix('.py')
            script.write_text(f'{body}\n', encoding='utf-8')
            path.write_text(f'@echo off\r\n"{sys.executable}" "{script}" %*\r\n', encoding='utf-8')
        else:
            path.write_text(f'#!{sys.executable}\n{body}\n')
            path.chmod(0o700)

    def cli_script(self, path, status=0):
        self.executable(path, f'''
import sys
assert sys.argv[1:] == ['--version']
print('private-output', file=sys.stderr)
print('KeePassXC 2.8.0')
sys.exit({status})
''')

    def invoke(self, result=PASS, status=0):
        output = io.StringIO()
        with (
            patch.dict(os.environ, self.env, RESULT=result, STATUS=str(status), clear=True),
            patch.object(gate, 'APP_CLI', self.app),
            patch.object(gate, 'CACHE_CLI', self.cache),
            patch.object(gate, 'WIN_CLI_CANDIDATES', ()),
            contextlib.redirect_stdout(output), contextlib.redirect_stderr(output),
        ):
            code = gate.main()
        self.assertNotIn('private-output', output.getvalue())
        self.assertNotIn(str(self.root), output.getvalue())
        return code, output.getvalue()

    def test_bad_override_never_falls_back_to_path(self):
        self.cli_script(self.cli)
        invalid = self.root / 'not-executable'
        invalid.touch()
        for value in ('', '   ', str(self.root / 'absent'), str(invalid), str(self.root)):
            with self.subTest(value=value):
                self.env['KEEVA_KEEPASSXC_CLI'] = value
                self.assertNotEqual(self.invoke()[0], 0)
                self.assertFalse(self.marker.exists())

    def test_missing_cli(self):
        self.assertNotEqual(self.invoke()[0], 0)
        self.assertFalse(self.marker.exists())

    def test_version_failure_stops_discovery(self):
        self.cli_script(self.cli, status=2)
        self.cli_script(self.app)
        for override in (False, True):
            if override:
                self.env['KEEVA_KEEPASSXC_CLI'] = str(self.cli)
            self.assertNotEqual(self.invoke()[0], 0)
            self.assertFalse(self.marker.exists())

    def test_requires_complete_successful_results(self):
        self.cli_script(self.cli)
        for result in ('', EMPTY, PASS + '\ntest result: malformed',
                       PASS + '\n' + PASS.replace('0 ignored', '1 ignored'),
                       PASS.replace('0 failed', '1 failed') + '\n' + PASS):
            with self.subTest(result=result):
                self.assertNotEqual(self.invoke(result)[0], 0)
        self.assertNotEqual(self.invoke(PASS, status=1)[0], 0)

    def test_discovery_order_and_sanitized_summary(self):
        self.env['CARGO_ARGS'] = self.env['KEEVA_CARGO_ARGS']
        self.env['KEEVA_CARGO_ARGS'] = '--offline'
        for path in (self.cache, self.app, self.cli, self.explicit):
            self.cli_script(path)
            if path == self.explicit:
                self.env['KEEVA_KEEPASSXC_CLI'] = str(path)
            code, output = self.invoke(f'{EMPTY}\ntest smoke::round_trip ... ok\n{PASS}\n{PASS}')
            self.assertEqual(code, 0)
            self.assertEqual(self.marker.read_text(), str(path.resolve()))
            self.assertIn('2.8.0', output)
            self.assertIn('smoke::round_trip', output)
            self.assertIn('2 passed', output)
