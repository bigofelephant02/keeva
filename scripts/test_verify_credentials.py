"""Keep default credential coverage while allowing explicit targeted selection."""
import contextlib
import io
import unittest

import verify_credentials as verifier


class CredentialPlanTests(unittest.TestCase):
    def test_default_remains_all_96_unique_algorithm_and_credential_cases(self):
        cases = verifier.planned_cases(verifier.options([]))
        self.assertEqual(len(cases), 96)
        self.assertEqual(len(set(cases)), 96)
        self.assertEqual(cases[0], ('aes-aes', 'password', 'password'))
        self.assertEqual(cases[-1], ('argon2id-chacha', 'empty-combo', 'empty-combo'))
        for profile in verifier.PROFILES:
            self.assertEqual(sum(case[0] == profile for case in cases), 16)

    def test_one_profile_still_contains_all_16_mode_transitions(self):
        cases = verifier.planned_cases(verifier.options(['--profile', 'aes-aes']))
        self.assertEqual(set(cases), {('aes-aes', old, new) for old in verifier.MODES for new in verifier.MODES})

    def test_explicit_mode_subsets_do_not_create_duplicate_workspaces(self):
        cases = verifier.planned_cases(verifier.options([
            '--profile', 'aes-aes', '--profile', 'aes-aes',
            '--credentials-old', 'password', '--credentials-old', 'password',
            '--credentials-new', 'keyfile',
        ]))
        self.assertEqual(cases, [('aes-aes', 'password', 'keyfile')])

    def test_invalid_scope_or_unverified_archive_reuse_is_refused(self):
        for arguments in [
            ['--profile', 'unknown'], ['--credentials-old', 'unknown'], ['--credentials-new', 'unknown'],
            ['--reuse-native-build'], ['--reuse-native-build', '--native-archive-sha256', 'invalid'],
            ['--native-archive-sha256', '0' * 64],
        ]:
            with self.subTest(arguments=arguments), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as result:
                    verifier.options(arguments)
                self.assertEqual(result.exception.code, 2)


if __name__ == '__main__':
    unittest.main()
