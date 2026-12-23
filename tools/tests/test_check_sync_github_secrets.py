"""Unit tests for tools/sync_github_secrets.py without touching real secrets."""
import base64
from contextlib import redirect_stderr, redirect_stdout
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS = REPO_ROOT / 'tools'
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import sync_github_secrets as sync


class SyncGithubSecretsTests(unittest.TestCase):
    def test_signing_env_overrides_dotenv_and_filters_placeholders(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / '.env').write_text(
                'KEEVA_DROPBOX_CLIENT_ID="dropbox-from-env"\n'
                'KEEVA_ANDROID_KEY_ALIAS=env-alias\n',
                encoding='utf-8',
            )
            (root / '.signing.env').write_text(
                'KEEVA_ANDROID_KEY_ALIAS=signing-alias\n'
                'KEEVA_ANDROID_STORE_PASSWORD=CHANGE_ME\n'
                'KEEVA_MACOS_SIGN_IDENTITY=YOUR_MACOS_SIGN_IDENTITY_HERE\n',
                encoding='utf-8',
            )
            merged = sync.load_local_config(repo_root=root)
            self.assertEqual(merged['KEEVA_ANDROID_KEY_ALIAS'], 'signing-alias')
            self.assertEqual(merged['KEEVA_DROPBOX_CLIENT_ID'], 'dropbox-from-env')
            self.assertNotIn('KEEVA_ANDROID_STORE_PASSWORD', merged)
            self.assertNotIn('KEEVA_MACOS_SIGN_IDENTITY', merged)

    def test_prompts_p12_path_and_password(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / 'dir with spaces'
            root.mkdir()
            p12 = root / 'cert.p12'
            jks = root / 'release.jks'
            p12_bytes = b'SYNTHETIC-P12-BYTES'
            jks_bytes = b'SYNTHETIC-JKS-BYTES'
            p12.write_bytes(p12_bytes)
            jks.write_bytes(jks_bytes)
            escaped_p12 = f'"{p12}"' if os.name == 'nt' else str(p12).replace(' ', '\\ ')
            config = {
                'KEEVA_MACOS_SIGN_IDENTITY': 'Synthetic Signing CN',
                'KEEVA_ANDROID_STORE_FILE': str(jks),
                'KEEVA_ANDROID_STORE_PASSWORD': 'SYNTHETIC-STORE-PASSWORD',
                'KEEVA_ANDROID_KEY_ALIAS': 'synthetic-alias',
                'KEEVA_ANDROID_KEY_PASSWORD': 'SYNTHETIC-KEY-PASSWORD',
                'KEEVA_DROPBOX_CLIENT_ID': 'SYNTHETIC-DROPBOX-KEY',
            }
            with patch('builtins.input', return_value=escaped_p12) as mock_input, patch.object(
                sync.getpass,
                'getpass',
                return_value='SYNTHETIC-P12-PASSWORD',
            ) as mock_prompt:
                secrets, variables, metadata = sync.resolve_payload(config, validate_certs=False)
                mock_input.assert_called_once()
                mock_prompt.assert_called_once()
            self.assertEqual(
                secrets['MACOS_SIGN_P12_BASE64'],
                base64.b64encode(p12_bytes).decode('ascii'),
            )
            self.assertEqual(
                secrets['ANDROID_KEYSTORE_BASE64'],
                base64.b64encode(jks_bytes).decode('ascii'),
            )
            self.assertEqual(variables, {'KEEVA_DROPBOX_CLIENT_ID': 'SYNTHETIC-DROPBOX-KEY'})
            stdout = io.StringIO()
            stderr = io.StringIO()
            with redirect_stdout(stdout), redirect_stderr(stderr):
                sync.sync_to_github('org/keeva', secrets, variables, metadata, dry_run=True)
            combined = stdout.getvalue() + stderr.getvalue()
            for sensitive in (
                'SYNTHETIC-P12-PASSWORD',
                'SYNTHETIC-STORE-PASSWORD',
                'SYNTHETIC-KEY-PASSWORD',
                'Synthetic Signing CN',
                'synthetic-alias',
                'SYNTHETIC-DROPBOX-KEY',
                secrets['MACOS_SIGN_P12_BASE64'],
                secrets['ANDROID_KEYSTORE_BASE64'],
            ):
                self.assertNotIn(sensitive, combined)
            for required in sync.REQUIRED_SECRET_KEYS:
                self.assertIn(f'DRY-RUN secret    {required}', stdout.getvalue())
            self.assertIn('DRY-RUN variable  KEEVA_DROPBOX_CLIENT_ID', stdout.getvalue())

    def test_parse_quoted_p12_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            p12 = Path(tmp) / 'my cert.p12'
            p12.write_bytes(b'x')
            with patch('builtins.input', return_value=f"'{p12}'"):
                self.assertEqual(sync.resolve_macos_p12_path(), p12.resolve())

    def test_parse_github_repo(self):
        self.assertEqual(sync.parse_github_repo('git@github.com:org/keeva.git'), 'org/keeva')
        self.assertEqual(sync.parse_github_repo('ssh://git@github.com/org/keeva.git'), 'org/keeva')
        self.assertEqual(sync.parse_github_repo('https://github.com/org/keeva.git'), 'org/keeva')
        self.assertEqual(sync.parse_github_repo('https://github.com/org/keeva/'), 'org/keeva')
        with self.assertRaises(ValueError):
            sync.parse_github_repo('https://example.com/org/keeva.git')

    def test_inspect_macos_p12_real_openssl(self):
        openssl = '/usr/bin/openssl' if Path('/usr/bin/openssl').is_file() else shutil.which('openssl')
        self.assertIsNotNone(openssl, 'openssl is required for macOS .p12 verification test')

        def build_p12(folder: Path, cn: str, with_code_signing: bool) -> Path:
            ext = 'extendedKeyUsage=codeSigning\n' if with_code_signing else 'basicConstraints=CA:FALSE\n'
            cnf = folder / 'cert.cnf'
            cnf.write_text(
                '[req]\n'
                'distinguished_name=dn\n'
                'prompt=no\n'
                'x509_extensions=ext\n'
                '[dn]\n'
                f'CN={cn}\n'
                '[ext]\n'
                f'{ext}',
                encoding='utf-8',
            )
            key = folder / 'key.pem'
            cert = folder / 'cert.pem'
            p12 = folder / 'cert.p12'
            subprocess.run(
                [
                    openssl, 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
                    '-utf8', '-config', str(cnf), '-keyout', str(key), '-out', str(cert),
                ],
                check=True,
                capture_output=True,
            )
            subprocess.run(
                [
                    openssl, 'pkcs12', '-export', '-inkey', str(key), '-in', str(cert),
                    '-passout', 'env:_PASS', '-out', str(p12),
                ],
                env={**os.environ, '_PASS': 'synthetic-pass'},
                check=True,
                capture_output=True,
            )
            return p12

        with tempfile.TemporaryDirectory() as tmp:
            good_dir = Path(tmp) / 'good'
            good_dir.mkdir()
            good_p12 = build_p12(good_dir, 'Keeva Synthetic 证书', with_code_signing=True)
            self.assertEqual(
                sync.inspect_macos_p12(good_p12, 'synthetic-pass'),
                'Keeva Synthetic 证书',
            )

            bad_dir = Path(tmp) / 'bad'
            bad_dir.mkdir()
            bad_p12 = build_p12(bad_dir, 'Keeva Code Signing', with_code_signing=False)
            with self.assertRaisesRegex(ValueError, 'Code Signing'):
                sync.inspect_macos_p12(bad_p12, 'synthetic-pass')

    def test_upload_passes_values_via_stdin_not_argv(self):
        secrets = {key: f'VAL-{key}' for key in sync.REQUIRED_SECRET_KEYS}
        variables = {'KEEVA_DROPBOX_CLIENT_ID': 'VAL-DROPBOX'}
        metadata = {key: 'len' for key in (*secrets, *variables)}
        calls = []

        def fake_run(cmd, **kwargs):
            calls.append((cmd, kwargs))
            return MagicMock(returncode=0, stdout='', stderr='')

        with patch.object(sync, 'ensure_gh_authenticated', return_value='/usr/bin/gh'), patch.object(
            sync.subprocess,
            'run',
            side_effect=fake_run,
        ), redirect_stdout(io.StringIO()):
            sync.sync_to_github('org/keeva', secrets, variables, metadata, dry_run=False)

        self.assertEqual(len(calls), 8)
        for cmd, kwargs in calls:
            for secret_value in (*secrets.values(), *variables.values()):
                self.assertNotIn(secret_value, ' '.join(cmd))
            self.assertIn('input', kwargs)
            self.assertTrue(kwargs['input'].startswith('VAL-'))


if __name__ == '__main__':
    unittest.main()
